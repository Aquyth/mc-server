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

			sh "docker run --rm -v ${hostWorkspace}:/work hadolint/hadolint hadolint --config /work/.hadolint.yaml /work/Dockerfile"
			sh "docker run --rm -v ${hostWorkspace}:/work koalaman/shellcheck /work/scripts/entrypoint.sh"
			sh "docker run --rm -v ${hostWorkspace}:/work koalaman/shellcheck /work/scripts/healthcheck.sh"
			}
		}
	}
	stage('Build') {
	    steps {
		script {
			def hostWorkspace = env.WORKSPACE.replace('/var/jenkins_home', '/srv/jenkins/home')
			def imageTag = "aquyth/mc-paper:26.3-273-${env.GIT_COMMIT.take(7)}"
			env.IMAGE_TAG = imageTag
			sh "docker build -f ${hostWorkspace}/Dockerfile -t ${imageTag} ${hostWorkspace}"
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
