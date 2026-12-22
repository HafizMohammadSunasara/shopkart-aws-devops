# ShopKart | AWS release demo

React storefront, FastAPI and PostgreSQL. A trusted Jenkins controller builds one image per release. SSM tells the application host to pull it. Nginx routes ALB requests to the container. No legacy host, migration or live payments.

## Publish from AWS CloudShell
Upload the ZIP using Actions → Upload file. Run these commands in a fresh directory.

    unzip ShopKart-AWS.zip
    cd shopkart
    bash publish.sh

The script uses GitHub CLI browser authentication, checks the owner and creates a private shopkart-aws-devops repository. It stops if that name already exists. Never paste a token into chat.

## Provision in us-east-1
Use a dedicated sandbox. EC2, IPv4, ALB, RDS, secrets, logs and storage can incur charges. Use synthetic data only.

1. Create a dedicated EC2 role called ShopKartController with AmazonSSMManagedInstanceCore. Launch an Ubuntu 24.04 x86_64 t3.medium controller with 25 GB disk, that role, public outbound connectivity and SSH from your IP only. Require IMDSv2. Do not expose Jenkins. Use CloudShell with separate provisioning credentials for Terraform so Jenkins does not inherit infrastructure admin rights.
2. In CloudShell from shopkart install Terraform if missing and prepare inputs. Replace both example values. Use your browser network's public IPv4, not CloudShell's.

    cd infra
    curl -fsSLO https://releases.hashicorp.com/terraform/1.11.4/terraform_1.11.4_linux_amd64.zip
    unzip terraform_1.11.4_linux_amd64.zip terraform
    export PATH="$PWD:$PATH"
    printf 'email = "you@example.com"\nviewer_cidr = "203.0.113.1/32"\ncontroller_role = "ShopKartController"\n' > terraform.tfvars
    bash init.sh
    terraform plan -out=demo.plan
    terraform apply demo.plan
    terraform output
    printf 'export REPO=%s\nexport INSTANCE=%s\n' "$(terraform output -raw repo)" "$(terraform output -raw instance)"

Confirm the SNS subscription email. Wait for the application instance to appear online in Systems Manager and check sudo cloud-init status --wait via Session Manager. The ALB stays unhealthy until first deploy. The DB subnets use the VPC main route table. The app uses public outbound routing without NAT and receives traffic only from the ALB.

3. Copy controller.sh to Ubuntu via MobaXterm or paste its contents in a file. Run sudo bash controller.sh. Put the two export lines printed above in /etc/shopkart.conf via sudo nano. Forward local port 8080 to localhost:8080 on the controller via MobaXterm SSH tunneling. Visit http://localhost:8080 and unlock with sudo cat /var/lib/jenkins/secrets/initialAdminPassword. Install suggested plugins including Git and Pipeline. Create a Pipeline job using Pipeline script from SCM, Git, HTTPS clone URL, private read-only GitHub credential, branch */main and Jenkinsfile. Build Now once to enable minute polling. Only trusted maintainers may edit this branch because Docker and SSM grant privileged execution.

4. Open the website output from the allowed IP after two healthy checks. Add products and place a demo order. For admin access use an SSM port forward from a workstation with AWS CLI and Session Manager plugin if already available.

    aws ssm start-session --region us-east-1 --target INSTANCE_ID --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["80"],"localPortNumber":["8888"]}'

Open http://localhost:8888 and use Admin. For browser-only verification without installing anything, connect to the application host using AWS Console Session Manager and run

    sudo bash -c 'curl -fsS -H "Authorization: Bearer $(cat /root/admin-token)" http://localhost/api/admin'

The token is in /root/admin-token. Never send it over the HTTP ALB. No TLS on the demo listener. Use ACM HTTPS, separate least-privilege DB users, secret refresh, backups and multiple targets before production. The demo uses RDS master credentials at runtime. Redeploy after password rotation. Single-host updates can briefly interrupt service.

## Presentation
Change Everyday essentials in store.js on GitHub. Show Jenkins stages, ECR tag, SSM command status, /api/health release and refreshed headline. Verify old orders remain. Open CloudWatch dashboard ShopKart and logs /shopkart/demo. To test SNS alone publish a clearly labeled demo message in the SNS console. To demonstrate the alarm on this isolated demo stop shop for two minutes via sudo docker stop shop and restore immediately with sudo docker start shop. Expect downtime. Check the alarm history and recovery email.

## Cleanup
Disable the job. In infra run terraform plan -destroy then terraform destroy only after reviewing the plan. This deletes demo orders without a final snapshot and removes images. Terminate the separate controller and remove its dedicated role when done. The versioned state bucket remains separate. Retire its versions and bucket only when no longer needed. Remove CloudShell credentials with gh auth logout when finished.
