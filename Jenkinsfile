pipeline {
    agent any

    parameters {
        choice(
    name: 'TEMPLATE',
    choices: [
        'linux/nginx',
        'windows/iis',
        'linux/mariadb/aws_mariadb_ubuntu.pkr.hcl',
        'linux/mariadb/aws_mariadb_debian.pkr.hcl',
        'linux/mariadb/aws_mariadb_rhel.pkr.hcl',
        'linux/mariadb/aws_mariadb_alma.pkr.hcl',
        'linux/mariadb/aws_mariadb_rocky.pkr.hcl',
        'linux/mariadb/aws_mariadb_suse.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_ubuntu.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_debian.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_rhel.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_alma.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_rocky.pkr.hcl',
        'linux/minecraft-java/aws_minecraft_suse.pkr.hcl',
        'linux/webissues/ubuntu.pkr.hcl',
        'linux/webissues/debian.pkr.hcl',
        'linux/webissues/rhel.pkr.hcl',
        'linux/webissues/alma.pkr.hcl',
        'linux/webissues/rocky.pkr.hcl',
        'linux/webissues/suse.pkr.hcl',
        'windows/mariadb',
        'windows/minecraft-java',
        'windows/webissues/windows-webissues.pkr.hcl',
        'linux/jenkins/ubuntu-jenkins.pkr.hcl',
        'linux/jenkins/debian-jenkins.pkr.hcl',
        'linux/jenkins/rhel-jenkins.pkr.hcl',
        'linux/jenkins/almalinux-jenkins.pkr.hcl',
        'linux/jenkins/rocky-jenkins.pkr.hcl',
        'linux/jenkins/suse-jenkins.pkr.hcl',
        'windows/jenkins/windows-2016-jenkins.pkr.hcl',
        'windows/jenkins/windows-2019-jenkins.pkr.hcl',
        'windows/jenkins/windows-2022-jenkins.pkr.hcl',
        'windows/jenkins/windows-2025-jenkins.pkr.hcl',
    ],
    description: 'What to Collect'
)
        booleanParam(name: 'RUN_BUILD', defaultValue: false, description: 'Run packer build')
    }

    environment {
        TEMPLATE_FILE = "${params.TEMPLATE.endsWith('.pkr.hcl') ? "shablons/amazon/${params.TEMPLATE}" : "shablons/amazon/${params.TEMPLATE}/${params.TEMPLATE.tokenize('/').last()}.pkr.hcl"}"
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

            sh '''
                set -eu

                echo "Checking Jenkins credentials file..."

                if [ ! -f "$PKR_VARS" ]; then
                    echo "ERROR: Credentials file not found"
                    exit 1
                fi

                if grep -qE '^[[:space:]]*instance_type[[:space:]]*=' "$PKR_VARS"; then
                    echo "SUCCESS: instance_type exists in Jenkins credentials"
                else
                    echo "ERROR: instance_type is missing in Jenkins credentials"
                    exit 1
                fi

                cp "$PKR_VARS" creds.pkrvars.hcl
                trap 'rm -f creds.pkrvars.hcl' EXIT

                echo "Checking copied credentials file..."

                if grep -qE '^[[:space:]]*instance_type[[:space:]]*=' creds.pkrvars.hcl; then
                    echo "SUCCESS: instance_type found in copied file"
                else
                    echo "ERROR: instance_type missing in copied file"
                    exit 1
                fi

                echo "Validating Packer template: $TEMPLATE_FILE"

                packer validate \
                    -var-file=creds.pkrvars.hcl \
                    "$TEMPLATE_FILE"
            '''
        }
    }
}

        stage('Build') {
            when { expression { params.RUN_BUILD } }
            steps {
                withCredentials([file(credentialsId: 'packer-creds', variable: 'PKR_VARS')]) {
                    sh 'rm -f creds.pkrvars.hcl && cp "$PKR_VARS" creds.pkrvars.hcl && packer build -var-file=creds.pkrvars.hcl "$TEMPLATE_FILE"; rc=$?; rm -f creds.pkrvars.hcl; exit $rc'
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

        stage('Push') {
            steps {
                withCredentials([usernamePassword(credentialsId: 'github-token', usernameVariable: 'GH_USER', passwordVariable: 'GH_TOKEN')]) {
                    sh '''
                        git config user.name "jenkins"
                        git config user.email "jenkins@localhost"
                        git checkout -B builds
                        git add builds/
                        git commit -m "Jenkins build $BUILD_NUMBER: $TEMPLATE" || true
                        git push -f "https://${GH_USER}:${GH_TOKEN}@github.com/kubadiba/packer-jenkins.git" HEAD:builds
                    '''
                }
            }
        }
    }
}
