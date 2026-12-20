pipeline {
    agent any
    stages {
        stage('Checkout') {
            steps {
                checkout scm
            }
        }
        stage('Lint') {
            steps {
                sh '''
                    docker run --rm -v "$PWD:/work" -w /work hadolint/hadolint hadolint Dockerfile
                    docker run --rm -v "$PWD:/work" -w /work koalaman/shellcheck scripts/*.sh
                '''
            }
        }
        stage('Hello') {
            steps {
                echo 'Jenkins checked out the repo and found the Jenkinsfile.'
                sh 'ls -la'
            }
        }
    }
}
