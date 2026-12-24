# Amazon ECS on AWS Fargate

## What it is

Amazon ECS runs the Docker container. Fargate is the launch type: AWS manages the servers, and the task only defines how much CPU and memory it needs.

## Resources

| Item | Value |
|---|---|
| Cluster | `aws-cloud-dashboard-cluster` |
| Service | `aws-cloud-dashboard-service` |
| Task definition family | `aws-cloud-dashboard-task` |
| Container name | `aws-cloud-dashboard` (port 5000) |
| Launch type | Fargate (Linux, X86_64) |
| Task size | 0.25 vCPU (256), 512 MB memory |
| Network mode | `awsvpc` (each task gets its own network interface and IP) |
| Execution role | `ecsTaskExecutionRole` (pulls the image from ECR and writes logs) |
| Logs | CloudWatch log group `/ecs/aws-cloud-dashboard-task`, stream prefix `ecs` |

## What happens on each deployment

1. The pipeline pushes a new image to ECR, tagged with the commit SHA.
2. The task definition in `ecs/task-definition.json` is rendered with that image.
3. A new task definition revision is registered.
4. The ECS service is updated to use the new revision.
5. ECS starts a new task. When it is healthy, the old task is stopped.

## Verify

- ECS console: the service shows a running task on the latest task definition revision.
- Open `http://<task-public-ip>:5000/health`. It returns `{"status": "healthy"}`.
- Check CloudWatch Logs for the container output.

## Cost note

A running Fargate task is billed per second. When not testing, set the service's desired count to 0.

## Current limitations

- No database settings are in the task definition, so `/deployments` does not work on ECS. It works locally with Docker Compose.
- No load balancer yet. The task is reached through its public IP.
- Planned: Application Load Balancer, RDS, Secrets Manager and a custom VPC.
