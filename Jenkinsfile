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
	stage('Deploy') {
            steps {
                sshagent(['ec2-deploy-key']) {
                    sh """
                        set -eu

                        # 1. Record current good tag as the rollback target
                        ssh -o StrictHostKeyChecking=accept-new deploy@${env.EC2_HOST} \\
                          'cd /opt/minecraft-app && grep "^IMAGE=" .env | cut -d= -f2- > .previous-image'

                        # 2. Point .env at this build's image
                        ssh deploy@${env.EC2_HOST} \\
                          "cd /opt/minecraft-app && sed -i 's|^IMAGE=.*|IMAGE=${env.IMAGE_TAG}|' .env"

                        # 3. Pull and start
                        ssh deploy@${env.EC2_HOST} \\
                          'cd /opt/minecraft-app && docker compose pull && docker compose up -d'

                        # 4. Poll until healthy (max ~180s)
                        HEALTHY=0
                        for i in \$(seq 1 36); do
                          STATUS=\$(ssh deploy@${env.EC2_HOST} 'docker compose -f /opt/minecraft-app/docker-compose.yml ps --format "{{.Status}}" 2>/dev/null || true')
                          case "\$STATUS" in
                            *healthy*) HEALTHY=1; break ;;
                          esac
                          sleep 5
                        done

                        if [ "\$HEALTHY" != "1" ]; then
                          echo 'Deploy unhealthy — rolling back'
                          ssh deploy@${env.EC2_HOST} \\
                            'cd /opt/minecraft-app && PREV=\$(cat .previous-image) && sed -i "s|^IMAGE=.*|IMAGE=\$PREV|" .env && docker compose pull && docker compose up -d'
                          exit 1
                        fi

                        echo "Deploy succeeded: ${env.IMAGE_TAG} is healthy"
                    """
                }
            }
        }
    }
}
