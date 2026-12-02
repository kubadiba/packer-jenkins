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

        stage('Validate') {
            steps {
                withCredentials([file(credentialsId: 'packer-creds', variable: 'PKR_VARS')]) {
                    sh 'packer fmt -check "$TEMPLATE_FILE"'
                    sh 'packer validate -var-file="$PKR_VARS" "$TEMPLATE_FILE"'
                }
            }
        }

        stage('Build') {
            when { expression { params.RUN_BUILD } }
            steps {
                withCredentials([file(credentialsId: 'packer-creds', variable: 'PKR_VARS')]) {
                    sh 'packer build -var-file="$PKR_VARS" "$TEMPLATE_FILE"'
                }
            }
        }

        stage('Copy') {
            steps {
                sh '''
                    mkdir -p builds
                    NAME=$(echo "$TEMPLATE" | tr / -)
                    if [ -f manifest.json ]; then
                        cp manifest.json "builds/$NAME-manifest.json"
                    fi
                    echo "$(date -Iseconds) build=$BUILD_NUMBER template=$TEMPLATE run_build=$RUN_BUILD" >> builds/history.log
                '''
            }
        }
    }
}
