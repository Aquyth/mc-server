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
		script {
			def hostWorkspace = env.WORKSPACE.replace('/var/jenkins_home', '/srv/jenkins/home')

			sh "docker run --rm -v ${hostWorkspace}:/work hadolint/hadolint /work/Dockerfile"
			sh "docker run --rm -v ${hostWorkspace}:/work koalaman/shellcheck /work/scripts/*.sh"
			}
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
