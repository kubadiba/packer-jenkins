pipeline {
    agent any

    parameters {
        choice(name: 'TEMPLATE', choices: ['linux/nginx', 'windows/iis'], description: 'Що збирати')
        booleanParam(name: 'RUN_BUILD', defaultValue: false, description: 'Запустити packer build')
    }

    environment {
        TEMPLATE_FILE = "shablons/amazon/${params.TEMPLATE}.pkr.hcl"
    }

    stages {
        stage('Init') {
            steps {
                sh 'packer init "$TEMPLATE_FILE"'
            }
        }
    }
}
