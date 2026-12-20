pipeline {
    agent any
    stages {
        stage('Hello') {
            steps {
		// poll scm - checkout proof (phase 7)
                echo 'Jenkins checked out the repo and found the Jenkinsfile.'
                sh 'ls -la'
            }
        }
    }
}
