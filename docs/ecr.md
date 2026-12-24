# Amazon ECR

## What it is

Amazon Elastic Container Registry (ECR) is AWS's private registry for Docker images. ECS pulls the application image from here when it starts a task.

## Setup

- Repository name: `aws-cloud-dashboard`
- Region: `ap-south-2`

## How the image gets there

The `publish` job in the GitHub Actions pipeline does this on every push to `main`:

1. Signs in to AWS through OIDC (temporary credentials, no stored keys).
2. Logs in to ECR with `aws-actions/amazon-ecr-login`.
3. Builds the image from `./app` and pushes it with two tags.

## Image tags

| Tag | Use |
|---|---|
| Commit SHA (`github.sha`) | Unique per commit. The ECS task definition uses this tag, so every deployment is traceable and can be rolled back. |
| `latest` | Always points to the newest image. Convenient for manual checks. |

## Manual check

```bash
aws ecr describe-images --repository-name aws-cloud-dashboard --region ap-south-2
```

## Why ECR

- It sits inside AWS, so ECS can pull images with IAM permissions.
- Images stay private to the account.
- It integrates with GitHub Actions through official actions.
