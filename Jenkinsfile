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
                        sh "docker build -f ${env.WORKSPACE}/Dockerfile -t ${imageTag} ${env.WORKSPACE}"
                        }
                }
        }
        stage('Scan') {
            steps {
                script {
                    def hostWorkspace = env.WORKSPACE.replace('/var/jenkins_home', '/srv/jenkins/home')

                    sh """
                        docker run --rm \\
                        -v /var/run/docker.sock:/var/run/docker.sock \\
                        -v ${hostWorkspace}:/workspace \\
                        aquasec/trivy:latest image \\
                        --ignorefile /workspace/.trivyignore \\
                        --severity HIGH,CRITICAL \\
                        --ignore-unfixed \\
                        --exit-code 1 \\
                        ${env.IMAGE_TAG}
                    """
                }
            }
        }
	stage('Smoke') {
            steps {
                sh """
                    set -eu
                    docker rm -f mc-smoke >/dev/null 2>&1 || true
                    docker volume rm mc-smoke-data >/dev/null 2>&1 || true
                    docker volume create mc-smoke-data >/dev/null
                    docker run --rm --user root -v mc-smoke-data:/data --entrypoint chown ${env.IMAGE_TAG} 1000:1000 /data
                    docker run -d --name mc-smoke -p 192.168.0.50:25567:25565 -e RCON_PASSWORD=smoke-test-only -v mc-smoke-data:/data ${env.IMAGE_TAG}
                    PASS=0
                    for i in \$(seq 1 36); do
                        if docker logs mc-smoke 2>&1 | grep -q 'Done ('; then
                            PASS=1
                            break
                        fi
                        sleep 5
                    done
                    if [ "\$PASS" = "1" ]; then
                        echo 'Smoke test passed: server reached Done'
                    else
                        echo 'Smoke test FAILED: no Done line within 180s'
                        docker logs --tail=50 mc-smoke || true
                    fi
                    docker rm -f mc-smoke >/dev/null 2>&1 || true
                    docker volume rm mc-smoke-data >/dev/null 2>&1 || true
                    [ "\$PASS" = "1" ]
                """
            }
        }
	stage('Push') {
	    steps {
		withCredentials([usernamePassword(credentialsId: 'dockerhub', usernameVariable: 'DH_USER', passwordVariable: 'DH_PASS')]) {
		    sh """
			echo "\$DH_PASS" | docker login -u "\$DH_USER" --password-stdin
			docker push ${env.IMAGE_TAG}
		    """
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
