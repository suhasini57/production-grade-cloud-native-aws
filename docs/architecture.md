# Architecture

## Overview

A small Flask application (AWS Cloud Operations Dashboard) is packaged in Docker and deployed to AWS automatically with GitHub Actions. It runs on Amazon ECS with AWS Fargate, so no servers are managed.

## Flow

```text
Push to GitHub (main)
    |
    v
GitHub Actions
    |-- test:    run pytest
    |-- build:   build the Docker image (not pushed)
    |-- publish: sign in to AWS with OIDC
    |            build and push the image to Amazon ECR
    |            register a new ECS task definition
    |            update the ECS service
    v
Amazon ECS (Fargate) runs the container
    |
    v
Amazon CloudWatch Logs
```

## Components

| Component | Purpose |
|---|---|
| Flask app | Serves `/`, `/health` and `/deployments` |
| Docker | Packages the app so it runs the same everywhere |
| Docker Compose | Runs the app with PostgreSQL on a laptop for local testing |
| GitHub Actions | Runs tests, builds the image and deploys on every push to `main` |
| IAM OIDC role | Gives GitHub temporary AWS access, so no access keys are stored |
| Amazon ECR | Stores the Docker images |
| Amazon ECS + Fargate | Runs the container without managing servers |
| CloudWatch Logs | Stores the container logs for troubleshooting |

## Notes

- PostgreSQL runs only locally with Docker Compose. The ECS task does not have a database yet, so `/health` and `/` work on AWS, while `/deployments` needs the database.
- Pull requests run the tests and the build only. Deployment happens only on a push to `main`.
- Region: `ap-south-2` (Hyderabad).
