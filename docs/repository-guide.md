# Repository Guide

## 1. Simple project overview and push-to-AWS flow

This repository contains a small Flask dashboard, its automated tests, a Docker image definition, local Docker Compose configuration, and a GitHub Actions workflow that deploys the application to Amazon ECS on AWS Fargate. Amazon ECR stores the image, and Amazon CloudWatch receives the container logs. PostgreSQL is configured for local development only; the current ECS task has no database connection configured.

### From a Git push to AWS

1. **Push or open a pull request against `main`.** `.github/workflows/ci.yml` runs for pushes and pull requests targeting `main`.
2. **Test the Flask app.** The `test` job checks out the repository, sets up Python 3.12, installs `app/requirements.txt` plus pytest, then runs `pytest -v tests/` from `app/`.
3. **Build-check the container.** After tests pass, the `build` job builds the Docker image from `app/` and verifies it exists. This job does not publish the image.
4. **Deploy only for a push to `main`.** The `publish` job waits for both earlier jobs and is skipped for pull requests. It uses GitHub's OIDC identity to assume the AWS role configured as the repository variable `AWS_ROLE_ARN`; it does not rely on long-lived AWS access keys in the workflow.
5. **Publish the image to Amazon ECR.** The workflow logs in to ECR in `ap-south-2`, builds the app image, and pushes two tags: the commit SHA for an immutable, traceable version and `latest` for convenience.
6. **Create a task-definition revision and update ECS.** The workflow replaces `REPLACE_WITH_ECR_IMAGE` in `ecs/task-definition.json` with the SHA-tagged image, registers the rendered task definition, and updates `aws-cloud-dashboard-service` in `aws-cloud-dashboard-cluster`.
7. **Run the container on Fargate.** ECS starts the task using the configured Linux/X86_64 runtime, 256 CPU units (0.25 vCPU), 512 MB memory, and container port 5000. The task definition sends container output to the `/ecs/aws-cloud-dashboard-task` CloudWatch log group using the `awslogs` driver.
8. **Verify the running app and logs.** When a task is running and networking permits access, `/health` returns a healthy response and `/` serves the dashboard. There is no load balancer in the current setup; the deployment notes describe direct testing through the task's network address. The service is scaled to zero between tests to limit Fargate compute charges.

For local development, `docker compose up --build -d` starts the Flask container and PostgreSQL. Compose supplies the DB environment variables and waits for PostgreSQL's health check before starting the app. The database initialization script creates a sample deployments table. This local database wiring is not present in the ECS task definition, so `/deployments` is not expected to work in the current AWS deployment.

## 2. Every file explained: what it is, how it works, and why

This section covers each file present in the repository when this guide was written, including the five tracked screenshots. The guide itself is included as the last entry. Directories are organizational containers rather than files. The file tree printed in the existing `README.md` is illustrative and is not an exact inventory: it lists an `architecture/` directory that is not present and omits the checked-in `db/` and screenshot files.

### Repository root and CI

#### `.gitignore`
- **What:** Git's list of local files and directories to leave untracked.
- **How:** It excludes Python bytecode/cache directories, virtual environments, `.env`, logs, and common editor settings.
- **Why:** Keeps machine-specific state, generated files, and local secrets out of source history.

#### `README.md`
- **What:** The repository's main landing page and project overview.
- **How:** Summarizes the app, AWS architecture, pipeline, setup, verification screenshots, and links to the focused documents in `docs/`.
- **Why:** Gives contributors and learners a starting point before they inspect implementation details.

#### `compose.yaml`
- **What:** The local multi-container development setup.
- **How:** Builds the app from `app/`, maps host port 5000, passes database settings through environment variables, and starts PostgreSQL 16 with a persistent named volume. A PostgreSQL health check gates app startup; `db/init.sql` is mounted into PostgreSQL's first-start initialization directory.
- **Why:** Lets developers exercise the Flask app and its database integration without deploying cloud resources. The named volume preserves local database data across ordinary container recreation.

#### `.github/workflows/ci.yml`
- **What:** The GitHub Actions continuous-integration and deployment workflow.
- **How:** Pull requests and pushes to `main` run tests, followed by a Docker build. Only a push to `main` runs the publish job, which assumes the AWS role through OIDC, pushes SHA and `latest` tags to ECR, renders the task definition, and deploys it to the named ECS service.
- **Why:** Automates quality checks for proposed changes while restricting AWS deployment to changes merged/pushed to the deployment branch; temporary OIDC credentials avoid stored AWS access keys.

### Application and tests

#### `app/.dockerignore`
- **What:** Files excluded from the Docker build context.
- **How:** Prevents Python cache/bytecode, `.env`, `.git`, and `.gitignore` from being sent as build inputs.
- **Why:** Keeps image builds smaller and avoids copying local secrets or irrelevant Git data into the build context.

#### `app/Dockerfile`
- **What:** Recipe for packaging the Flask service as a container image.
- **How:** Starts from `python:3.12-slim`, sets `/app` as the work directory, installs the listed dependencies, copies `app.py`, declares port 5000, and starts the app with Python.
- **Why:** A slim Python base reduces image size; copying requirements before application code allows Docker to reuse the dependency-install layer when only the app code changes. The direct Python command is simple for this learning project; it uses Flask's built-in server rather than a production WSGI server.

#### `app/app.py`
- **What:** Flask application and database-backed deployments endpoint.
- **How:** Defines `/` for dashboard HTML, `/health` for a JSON health response, and `/deployments` for a SQLAlchemy query against PostgreSQL. Database connection settings come from environment variables, with defaults for most fields; database query errors return an HTTP 500 response. The module starts Flask on `0.0.0.0:5000` when run directly.
- **Why:** Keeps the small demo's routes and database access in one place and lets the same code run inside Compose or a container. In the cloud deployment, the task definition does not supply database settings or a database service, so the database-backed route is a local integration feature rather than a currently available ECS feature.

#### `app/requirements.txt`
- **What:** Python runtime dependencies for the app.
- **How:** Lists Flask, SQLAlchemy, and `psycopg[binary]`, which the Dockerfile and CI install with pip.
- **Why:** Separates application dependencies from the base image and makes local, CI, and container setup repeatable. Versions are currently unpinned.

#### `app/tests/test_app.py`
- **What:** Focused pytest tests for the Flask app.
- **How:** Adds the app directory to Python's import path, imports the Flask app, creates Flask test clients, and checks that `/health` returns HTTP 200 with `healthy` status and `/` returns HTTP 200 with the dashboard title.
- **Why:** Tests the basic routes without opening a network port or requiring AWS. These tests do not exercise the PostgreSQL-backed `/deployments` route.

### Database and ECS configuration

#### `db/init.sql`
- **What:** PostgreSQL initialization SQL for the local Compose database.
- **How:** Creates the `deployments` table if missing and inserts a sample `aws-cloud-dashboard` development deployment row. The official Postgres image runs it when initializing a new, empty data directory.
- **Why:** Provides deterministic sample data for trying the app's database query locally without a separate manual setup step. It is not a schema migration system and will not be re-run just because an existing named volume is reused.

#### `ecs/task-definition.json`
- **What:** ECS task definition template describing the application container.
- **How:** Specifies the task family, ECS execution role, `awsvpc` networking, Fargate compatibility, Linux/X86_64, CPU/memory allocation, container name and port, and CloudWatch logging settings. Its image is a placeholder replaced by the deployment workflow before registration.
- **Why:** Keeps the runtime contract in version control and allows each deployment to register a revision pointing at the exact commit-tagged image. It configures log delivery but does not define an application database, load balancer, or application secrets.

### Project documentation

#### `docs/architecture.md`
- **What:** Short description and flow diagram for the implemented architecture.
- **How:** Describes the push-to-main workflow and roles of Flask, Docker, Compose, OIDC, ECR, ECS/Fargate, and CloudWatch. It explicitly distinguishes local PostgreSQL from the current ECS task.
- **Why:** Provides a concise architecture reference without requiring a reader to infer the deployment path from workflow code.

#### `docs/cloudwatch.md`
- **What:** A broad CloudWatch learning and operations note.
- **How:** Explains metrics, dimensions, alarms, log groups/streams, ECS logging, the CloudWatch Agent, troubleshooting, and AWS CLI examples. It also includes an EC2 CPU-alarm exercise and observed monitoring notes, which are broader than the app's ECS deployment.
- **Why:** Captures observability concepts and operational lessons. Treat its exercise values as documentation examples/observations, not as configuration created by this repository's deployment workflow.

#### `docs/docker.md`
- **What:** Introductory notes about containerizing the Flask app.
- **How:** Explains the Dockerfile's stages and shows a command to build the image.
- **Why:** Gives newcomers a small conceptual explanation and manual starting point; the automated build itself is defined in `.github/workflows/ci.yml`.

#### `docs/ecr.md`
- **What:** Notes on the project's Amazon ECR image registry.
- **How:** Identifies the repository and region, explains the workflow's OIDC login/build/push sequence, and contrasts SHA and `latest` image tags.
- **Why:** Explains how a built container becomes an image ECS can pull and how commit-specific deployment versions stay identifiable.

#### `docs/ecs-deployment.md`
- **What:** Detailed deployment record and operating notes for the ECS/Fargate rollout.
- **How:** Documents AWS resource names and settings, CI/CD, task definitions, networking, verification, CloudWatch logs, troubleshooting, cost cleanup, and future plans.
- **Why:** Preserves the steps and results of the live deployment exercise. Time-specific identifiers and test outcomes in this document are historical notes, not values dynamically discovered or updated by the application.

#### `docs/ecs.md`
- **What:** Concise reference for the ECS cluster, service, task, and Fargate behavior.
- **How:** Summarizes the resource settings, deployment sequence, verification checks, cost note, and current limitations such as the absent database and load balancer.
- **Why:** Gives readers a compact operational summary alongside the more detailed deployment report.

#### `docs/images/cloudwatch-logs.png`
- **What:** Screenshot illustrating CloudWatch application logs.
- **How:** Referenced by `README.md` as evidence/example of the project's CloudWatch logging view.
- **Why:** Makes the documented logging outcome visible without requiring AWS console access.

#### `docs/images/ecs-health-check.png`
- **What:** Screenshot illustrating the health check against the ECS-hosted app.
- **How:** Embedded in `README.md` under the ECS Fargate health-check note.
- **Why:** Shows the deployed endpoint verification visually.

#### `docs/images/ecs-service.png`
- **What:** Screenshot of the ECS service view.
- **How:** Embedded in `README.md` as deployment verification evidence.
- **Why:** Helps readers recognize the service status in the AWS console.

#### `docs/images/github-actions-success.png`
- **What:** Screenshot of a successful GitHub Actions run.
- **How:** Embedded in `README.md` alongside the CI/CD verification notes.
- **Why:** Shows the pipeline completing successfully in the repository interface.

#### `docs/images/health-check.png`
- **What:** Screenshot of the local Docker Compose health check.
- **How:** Embedded in `README.md` under local verification.
- **Why:** Illustrates the app responding in the local development setup.

### This guide

#### `docs/repository-guide.md`
- **What:** This two-part overview and repository file reference.
- **How:** Summarizes the actual GitHub Actions-to-AWS path, then explains each repository file by purpose, behavior, and design rationale.
- **Why:** Helps a new reader understand both the deployment sequence and where each implementation or supporting document lives before making changes.
