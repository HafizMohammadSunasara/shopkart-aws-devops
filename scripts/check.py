"""Offline contract checks. Run from repo root with PyYAML and jq installed."""
import json, os, pathlib, subprocess, tempfile, yaml

for file in ['deploy.sh','controller.sh',*pathlib.Path('scripts').glob('*.sh'),*pathlib.Path('infra').glob('*.sh')]:
    subprocess.run(['bash','-n',str(file)],check=True)

def objects(path):
    return {x['kind']:x for x in yaml.safe_load_all(pathlib.Path(path).read_text())}

a=objects('k8s/access.yaml')
k=objects('k8s/app.yaml')
assert len(a)==3 and len(k)==6
assert a['Role']['rules'][0]['resourceNames']==['shopkart']
assert 'secrets' not in str(a['Role'])
assert a['RoleBinding']['subjects'][0]['name']=='shopkart-release'
assert all(x['metadata']['namespace']=='shopkart' for x in k.values())
d=k['Deployment']['spec']
s=k['Service']['spec']
assert d['selector']['matchLabels']==d['template']['metadata']['labels']==s['selector']
assert k['PodDisruptionBudget']['spec']['selector']==d['selector']
assert d['replicas']==k['HorizontalPodAutoscaler']['spec']['minReplicas']==2
assert k['HorizontalPodAutoscaler']['spec']['maxReplicas']==4
c=d['template']['spec']['containers'][0]
assert s['ports'][0]['targetPort']==c['ports'][0]['name']
assert c['ports'][0]['containerPort']==8000
assert c['readinessProbe']['httpGet']['path']==k['Ingress']['metadata']['annotations']['alb.ingress.kubernetes.io/healthcheck-path']
assert k['Ingress']['spec']['rules'][0]['http']['paths'][0]['backend']['service']['port']['number']==s['ports'][0]['port']
assert objects('k8s/init-db.yaml')['Pod']['spec']['automountServiceAccountToken'] is False

# Run the actual release script with stub executables. No network or AWS credentials.
with tempfile.TemporaryDirectory() as td:
    root=pathlib.Path(td)
    for tool,body in {
        'docker':'if [[ $1 == login ]]; then cat >/dev/null; fi',
        'aws':"""case "$1 $2" in
            'ecr get-login-password') echo mock ;;
            'ecr describe-images') echo "$DIGEST" ;;
            'eks update-kubeconfig') : ;;
            *) exit 9 ;;
        esac""",
        'kubectl':"""shift 2
          case "$1" in
           get) if [[ "$*" == *jsonpath* ]]; then echo "$REPO@$DIGEST"
                elif [[ $MODE != first ]]; then cat "$WORK/before"; fi ;;
           patch) echo "${!#}" >> "$WORK/patches" ;;
           rollout) if [[ $MODE == fail && ! -f "$WORK/tried" ]]; then touch "$WORK/tried"; exit 1; fi ;;
           *) exit 10 ;;
          esac"""
    }.items():
        f=root/tool
        f.write_text('#!/bin/bash\nset -eu\n'+body+'\n')
        f.chmod(0o755)
    c['image']='previous'
    c['env'][0]['value']='old'
    (root/'before').write_text(json.dumps(k['Deployment']))
    for mode in ['first','success','fail']:
        path=root/'patches'
        path.unlink(missing_ok=True)
        env=dict(os.environ,PATH=td+':'+os.environ['PATH'],REPO='123456789012.dkr.ecr.us-east-1.amazonaws.com/shopkart-eks',
                 DIGEST='sha256:'+'a'*64,BUILD_NUMBER='7',CLUSTER='shopkart-eks',WORK=td,MODE=mode)
        result=subprocess.run(['bash','deploy.sh'],env=env,capture_output=True,text=True,timeout=20)
        assert result.returncode==int(mode=='fail'), (result.stdout,result.stderr)
        if mode=='first':
            assert 'Image published only' in result.stdout and not path.exists()
        else:
            changes=[json.loads(x)['spec']['template']['spec']['containers'][0] for x in path.read_text().splitlines()]
            assert changes[0]['image']==env['REPO']+'@'+env['DIGEST']
            assert len(changes)==(2 if mode=='fail' else 1)
            if mode=='fail':
                assert changes[-1]['image']=='previous' and changes[-1]['env'][0]['value']=='old'
        print('Mock delivery passed:',mode)
print('Shell syntax and Kubernetes contracts passed')
