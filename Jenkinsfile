pipeline {
  agent any
  options { disableConcurrentBuilds() }
  triggers { pollSCM('* * * * *') }
  environment { AWS_DEFAULT_REGION = 'us-east-1' }
  stages {
    stage('Build and test') {
      steps { sh '''
        set -eu
        docker build -t shop:$BUILD_NUMBER .
        docker run --rm shop:$BUILD_NUMBER python test_app.py
      ''' }
    }
    stage('Publish to ECR and update EKS') {
      steps { sh '. /etc/shopkart.conf && bash deploy.sh' }
    }
  }
}
