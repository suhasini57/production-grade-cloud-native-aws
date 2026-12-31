# Repository Guide

## 1. Simple project overview and push-to-AWS flow

This repository contains a small Flask dashboard, its automated tests, a Docker image definition, local Docker Compose configuration, and a GitHub Actions workflow that deploys the application to Amazon ECS on AWS Fargate. Amazon ECR stores the image, and Amazon CloudWatch receives the container logs. PostgreSQL is configured for local development only; the current ECS task has no database connection configured.

### From a Git push to AWS

1. **Push or open a pull request against `main`.** `.github/workflows/ci.yml` runs for pushes and pull requests targeting `main`.
2. **Test the Flask app.** The `test` job checks out the repository, sets up Python 3.12, installs `app/requirements.txt` plus pytest, then runs `pytest -v tests/` from `app/`.
3. **Build-check the container.** After tests pass, the `build` job builds the Docker image from `app/` and verifies it exists. This job does not publish the image.
4. **Deploy only for a push to `main`.** The `publish` job waits for both earlier jobs and is skipped for pull requests. It uses GitHub's OIDC identity to assume the AWS role configured as the repository variable `AWS_ROLE_ARN`; it does not rely on long-lived AWS access keys in the workflow.
5. **Publish the image to Amazon ECR.** The workflow logs in to ECR in `ap-south-2`, builds the app image, and pushes two tags: the commit SHA for a commit-specific, traceable version and `latest` for convenience.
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
- **What:** This overview, repository file reference, and technology inventory.
- **How:** Summarizes the actual GitHub Actions-to-AWS path, explains each repository file, and inventories the AWS services, DevOps tools, and libraries by role and impact.
- **Why:** Helps a new reader understand the deployment sequence, project components, and where supporting implementation details live before making changes.

## 3. AWS services, DevOps tools, and libraries

This inventory distinguishes components used by the running app and deployment pipeline from services that appear only in learning notes or the roadmap. “If removed” describes impact on this repository's current behavior; removing a planned or study-only item does not stop the deployed app.

The library entries cover direct dependencies and Python standard-library modules imported by the checked-in code. `app/requirements.txt` does not pin versions, so the exact set of transitive package versions is resolved at install time.

### AWS services and AWS building blocks

#### AWS Identity and Access Management (IAM) — used
- **Definition:** AWS service that manages identities, roles, and permissions.
- **What it does:** The GitHub Actions deployment role grants the workflow temporary deployment permissions; the ECS task execution role lets ECS pull images and publish logs.
- **Why it is used:** The workflow needs AWS access, and the task needs permissions to start correctly without embedding credentials in the image.
- **How it connects:** GitHub OIDC lets the workflow assume its IAM role; ECS uses the execution role with ECR and CloudWatch Logs.
- **If removed:** The workflow cannot assume its deployment role, and ECS tasks may fail to pull the private image or initialize logging.

#### GitHub OpenID Connect (OIDC) federation — used
- **Definition:** A trust protocol that lets GitHub Actions present a short-lived identity to AWS; it is not itself an AWS service.
- **What it does:** Establishes the workflow's identity so AWS can issue temporary role credentials.
- **Why it is used:** Avoids storing long-lived AWS access keys in GitHub secrets.
- **How it connects:** The workflow requests an OIDC token, and the AWS IAM role's trust policy authorizes the workflow to assume it.
- **If removed:** The publish job loses its configured secure path to AWS and ECR/ECS deployment fails unless another authentication method is deliberately configured.

#### AWS Security Token Service (STS) — used
- **Definition:** AWS service that issues temporary security credentials and reports caller identity.
- **What it does:** The workflow's `aws sts get-caller-identity` step confirms which AWS identity was assumed.
- **Why it is used:** Verifies authentication before publishing or deploying.
- **How it connects:** GitHub OIDC credentials are used to call STS; the returned identity belongs to the assumed IAM role.
- **If removed:** The identity-verification step fails; the later AWS actions also depend on the OIDC role credentials.

#### Amazon Elastic Container Registry (ECR) — used
- **Definition:** AWS-managed registry for container images.
- **What it does:** Stores the app image built by the publish job.
- **Why it is used:** ECS needs a private, AWS-accessible place from which to pull the version being deployed.
- **How it connects:** GitHub Actions pushes SHA and `latest` tags to ECR; the rendered ECS task definition refers to the SHA-tagged image, which the ECS execution role pulls.
- **If removed:** The pipeline has nowhere to publish the image and ECS cannot pull the app image.

#### Amazon Elastic Container Service (ECS) — used
- **Definition:** AWS container orchestration service that manages task definitions, clusters, and services.
- **What it does:** Runs and updates the dashboard task through the `aws-cloud-dashboard-service` service in `aws-cloud-dashboard-cluster`.
- **Why it is used:** Provides the managed deployment and service lifecycle for the container.
- **How it connects:** The deployment action registers a task definition revision; the ECS service launches it on Fargate using an image from ECR and sends logs to CloudWatch.
- **If removed:** There is no AWS orchestrator to run or update the application container.

#### AWS Fargate — used
- **Definition:** Serverless compute option for running ECS tasks without managing EC2 container hosts.
- **What it does:** Supplies the CPU and memory for the Flask container.
- **Why it is used:** Lets this project run a container without provisioning and maintaining servers.
- **How it connects:** ECS schedules the task on Fargate; the task definition specifies 256 CPU units, 512 MB memory, and `awsvpc` networking.
- **If removed:** The current Fargate task cannot launch; another ECS capacity provider or launch type would have to be configured.

#### Amazon CloudWatch Logs — used
- **Definition:** AWS service for collecting and storing application and service log events.
- **What it does:** Receives the container's standard output and error.
- **Why it is used:** Makes startup and runtime output available for deployment troubleshooting.
- **How it connects:** The `awslogs` driver in `ecs/task-definition.json` targets `/ecs/aws-cloud-dashboard-task`; the ECS execution role authorizes log delivery.
- **If removed:** Application logs are no longer available in the configured centralized log destination, and task startup may fail if the logging configuration remains mandatory.

#### Amazon CloudWatch metrics and alarms — learning documentation
- **Definition:** CloudWatch capabilities for collecting time-series measurements and evaluating them against thresholds.
- **What it does:** `docs/cloudwatch.md` explains EC2 CPU metrics, alarm states, and CLI queries.
- **Why it is included:** It records observability exercises and operating concepts, not an alarm required by the Flask deployment.
- **How it connects:** The notes discuss EC2 metrics and compare monitoring with log collection; the deployed ECS task specifically uses CloudWatch Logs.
- **If removed:** The app deployment and its log configuration continue to work; only the documented metrics/alarm exercise and related learning material are lost.

#### Amazon VPC — used in deployment configuration
- **Definition:** A logically isolated virtual network in AWS.
- **What it does:** Contains the network locations and traffic controls used by the Fargate task.
- **Why it is used:** The task needs network connectivity to pull its ECR image, send logs, and serve permitted requests.
- **How it connects:** The ECS task uses `awsvpc` networking and is placed into a subnet in the VPC.
- **If removed or misconfigured:** The task may not start or reach AWS dependencies. The deployment notes record tested VPC details; this repository does not provision the VPC.

#### Amazon VPC subnet — used in deployment configuration
- **Definition:** A range of IP addresses in a VPC where resources can be placed.
- **What it does:** Provides the network placement for the Fargate task.
- **Why it is used:** ECS needs a subnet selection when launching a task with `awsvpc` networking.
- **How it connects:** ECS attaches the task network interface in the chosen subnet; routes and security groups determine connectivity.
- **If removed or misconfigured:** ECS cannot place the task in that subnet or the task may lose required network access. Subnets are recorded in deployment notes, not created by this repository.

#### AWS security group — used in deployment configuration
- **Definition:** Stateful virtual firewall attached to network interfaces.
- **What it does:** Controls permitted inbound and outbound task traffic.
- **Why it is used:** Restricts access to the Fargate task, including the app's port 5000.
- **How it connects:** The task's network interface is associated with the security group; the deployment notes record temporary testing rules.
- **If removed or misconfigured:** Valid traffic may be blocked or unintended traffic allowed. The tested rules are historical and are not provisioned by this repository.

#### Elastic network interface (ENI) and task IP — used by Fargate
- **Definition:** A virtual network interface through which a resource communicates in a VPC.
- **What it does:** Gives each `awsvpc` Fargate task its network connection and address.
- **Why it is used:** The running container needs network access to AWS services and to receive HTTP requests.
- **How it connects:** ECS provisions the interface in the selected subnet and applies the task's security group.
- **If removed or unavailable:** The task cannot communicate over the configured network; ECS/Fargate manages this resource rather than this repository.

#### Amazon EC2 — learning exercise, not the app host
- **Definition:** AWS virtual-machine service.
- **What it does:** An EC2 instance is the subject of the CPU metric and alarm exercise in `docs/cloudwatch.md`.
- **Why it is included:** The documentation demonstrates CloudWatch metric discovery and alarm interpretation.
- **How it connects:** CloudWatch monitors the instance's `CPUUtilization`; the Flask app itself runs as an ECS/Fargate task, not on EC2.
- **If removed:** The current app deployment is unaffected; only that EC2-based CloudWatch exercise has no target.

#### CloudWatch Agent — conceptual only
- **Definition:** Software agent that collects additional operating-system metrics and logs for CloudWatch.
- **What it does:** The docs describe possible memory, disk, and log collection.
- **Why it is included:** It is discussed as an observability option, not installed or configured by this repository.
- **How it connects:** If added to a supported host, it would publish data to CloudWatch; the current ECS task uses the `awslogs` driver instead.
- **If removed:** Nothing in the current build or deployment breaks; only the conceptual material would be removed.

#### AWS CloudTrail — reference only
- **Definition:** AWS service that records account activity and API events.
- **What it does:** The CloudWatch learning notes describe it as a way to investigate who performed an AWS action.
- **Why it is included:** It helps distinguish audit trails from monitoring metrics and application logs.
- **How it connects:** It complements CloudWatch but is not configured by this repository's deployment.
- **If removed:** The app and pipeline are unaffected; only the service comparison in `docs/cloudwatch.md` is lost.

#### AWS Config — reference only
- **Definition:** AWS service that records resource configurations and tracks configuration changes.
- **What it does:** The learning notes describe reviewing changes such as security-group configuration.
- **Why it is included:** It provides a conceptual comparison with CloudWatch and CloudTrail.
- **How it connects:** It can complement operational monitoring, but this repository does not configure it.
- **If removed:** The app and pipeline are unaffected; only the service comparison in `docs/cloudwatch.md` is lost.

#### Amazon EBS — cost reference only
- **Definition:** Persistent block storage for AWS compute resources.
- **What it does:** It can continue to incur storage charges even when an attached EC2 instance is stopped, as noted in the CloudWatch cost guidance.
- **Why it is included:** The note illustrates that stopping compute does not always stop all AWS costs.
- **How it connects:** It relates to the EC2 cost example in the learning document, not to the Fargate task definition.
- **If removed:** The app is unaffected; only that cost example becomes inapplicable.

#### Application Load Balancer (ALB) — planned
- **Definition:** A managed load balancer that routes HTTP/HTTPS requests to targets.
- **What it would do:** Provide a stable application entry point and distribute requests to ECS tasks.
- **Why it is listed:** It is a planned production improvement; current verification used direct task networking.
- **How it connects:** If implemented, it would route to the ECS service, with security groups controlling traffic between the load balancer and tasks.
- **If removed:** Nothing in the current deployment breaks; the app remains without a load balancer and would need another access path.

#### Amazon RDS — planned
- **Definition:** AWS managed relational database service.
- **What it would do:** Host the PostgreSQL data used by `/deployments` outside the app container.
- **Why it is listed:** It is a roadmap option for replacing the local-only Postgres container with managed database hosting.
- **How it connects:** If implemented, Flask would connect over the VPC to RDS using configured credentials and network permissions.
- **If removed:** The current deployment is unchanged; the ECS app still has no database and `/deployments` remains unavailable there.

#### AWS Secrets Manager — planned
- **Definition:** Managed service for storing and retrieving application secrets.
- **What it would do:** Store database credentials or other sensitive configuration outside the repository.
- **Why it is listed:** It is a planned improvement for production secret handling.
- **How it connects:** If implemented, ECS task configuration and IAM permissions would allow the app to retrieve its secret at startup or runtime.
- **If removed:** The current task is unchanged because it does not retrieve secrets from this service; any future secure secret integration would need another source.

#### Amazon Route 53 — planned
- **Definition:** AWS DNS service for managing domain records.
- **What it would do:** Map a project domain name to an application endpoint.
- **Why it is listed:** It appears as a future enhancement for a user-friendly public URL.
- **How it connects:** If implemented, a DNS record could point to a future load balancer or other stable endpoint.
- **If removed:** The current task remains accessible only through its configured network address; there is no DNS integration to break.

#### Amazon CloudFront — planned
- **Definition:** AWS content delivery network that caches and distributes content at edge locations.
- **What it would do:** Provide edge delivery and caching in front of an application endpoint.
- **Why it is listed:** It is named as a future enhancement, not part of the current request path.
- **How it connects:** If implemented, it could use an ALB or other origin, optionally with Route 53 DNS and WAF protections.
- **If removed:** No current app behavior changes; there is no CloudFront distribution in this project.

#### AWS Web Application Firewall (WAF) — planned
- **Definition:** Managed firewall for filtering HTTP/HTTPS web requests.
- **What it would do:** Apply web request rules to reduce exposure to common web attacks.
- **Why it is listed:** It is a roadmap security improvement.
- **How it connects:** If implemented, it could protect an ALB or CloudFront distribution placed in front of the app.
- **If removed:** The current deployment is unchanged; no WAF rules currently filter its traffic.

#### Amazon Elastic Kubernetes Service (EKS) — planned learning topic
- **Definition:** AWS managed Kubernetes control plane service.
- **What it would do:** Run containerized workloads orchestrated by Kubernetes.
- **Why it is listed:** The README identifies Kubernetes/EKS as a future learning enhancement, not the current runtime.
- **How it connects:** If implemented, it would be an alternative platform to ECS/Fargate and would require Kubernetes manifests and cluster configuration.
- **If removed:** The current ECS deployment is unaffected; only the planned EKS learning path is dropped.

### DevOps and delivery tools

#### Git — used
- **Definition:** Distributed version-control system.
- **What it does:** Tracks source and documentation changes and supplies commit identity.
- **Why it is used:** Provides change history and a commit SHA for image tagging.
- **How it connects:** Developers push commits to GitHub; GitHub Actions builds and deploys the selected commit.
- **If removed:** The repository loses its version history and the documented push-triggered workflow cannot run as designed.

#### GitHub — used
- **Definition:** Hosted platform for Git repositories and automation.
- **What it does:** Hosts the source, pull requests, workflow definitions, and workflow runs.
- **Why it is used:** Centralizes collaboration and provides the event source and execution platform for CI/CD.
- **How it connects:** GitHub events trigger Actions; the workflow uses GitHub OIDC to request AWS access.
- **If removed:** The current source host and Actions trigger/execution path disappear; another host and CI platform would need to replace them.

#### GitHub Actions — used
- **Definition:** GitHub's workflow automation service.
- **What it does:** Runs tests, builds the image, and conditionally publishes and deploys it.
- **Why it is used:** Automates the steps from a repository event to AWS without a separately managed CI server.
- **How it connects:** Runs the actions below on GitHub-hosted runners, then authenticates to AWS through OIDC.
- **If removed:** No automated tests, image publication, or ECS deployment run from repository events.

#### GitHub-hosted `ubuntu-latest` runner — used
- **Definition:** A temporary Linux virtual machine supplied by GitHub Actions for a job.
- **What it does:** Provides the shell, Python, and Docker environment for workflow steps.
- **Why it is used:** Gives the pipeline an execution environment without maintaining a CI server.
- **How it connects:** The workflow's test, build, and publish jobs run on this runner.
- **If removed:** Those jobs have no configured machine on which to execute.

#### Docker — used
- **Definition:** Container image and runtime tooling.
- **What it does:** Packages the Flask application and its Python dependencies into an image.
- **Why it is used:** Produces a portable artifact that runs locally and on ECS.
- **How it connects:** The Dockerfile and build actions create the image; Compose runs it locally; ECR stores it; ECS/Fargate runs it in AWS.
- **If removed:** The project cannot build or run the app using its current container workflow.

#### Docker Compose — used locally
- **Definition:** Tool for defining and running a group of related containers.
- **What it does:** Starts Flask and PostgreSQL together for local development.
- **Why it is used:** Provides repeatable local integration testing without AWS.
- **How it connects:** Reads `compose.yaml`, builds the app image with Docker, and starts the Postgres image with `db/init.sql`.
- **If removed:** Local multi-container startup and the documented `docker compose` workflow break; the GitHub Actions ECS deployment is separate.

#### Docker Buildx — used in CI
- **Definition:** Docker's extended build tool for building container images.
- **What it does:** Sets up the builder used by the workflow's image build steps and supports GitHub Actions layer caching.
- **Why it is used:** Makes CI image building consistent and cacheable.
- **How it connects:** `docker/setup-buildx-action` configures it, and `docker/build-push-action` uses it to build/push from `app/`.
- **If removed:** The current Buildx-based image build steps cannot run as configured.

#### Docker Hub — used as the default public image registry
- **Definition:** Public registry that hosts container images.
- **What it does:** Supplies the `python:3.12-slim` and `postgres:16` base images referenced by the Dockerfile and Compose configuration.
- **Why it is used:** The project can build its app image and start its local database from maintained upstream images.
- **How it connects:** Docker pulls these images before building the app container or starting PostgreSQL; the resulting app image is pushed to ECR for AWS deployment.
- **If removed:** Builds or local startup fail unless the images are mirrored or another registry is configured. The deployed app image already in ECR is not itself hosted in Docker Hub.

#### AWS CLI — used in documentation and verification commands
- **Definition:** Command-line client for AWS APIs.
- **What it does:** The docs show commands for checking caller identity, ECR images, ECS service state, and CloudWatch metrics/logs.
- **Why it is used:** Provides a repeatable way to inspect and troubleshoot AWS resources manually.
- **How it connects:** It uses AWS credentials and a selected region to call the same AWS services discussed above.
- **If removed:** Automated deployment remains based on GitHub Actions, but the documented manual inspection and cleanup commands cannot be run with the AWS CLI.

#### `curl` — used for endpoint checks
- **Definition:** Command-line HTTP client.
- **What it does:** Sends requests to `/health` and `/` in the local and deployment verification examples.
- **Why it is used:** Quickly checks that the HTTP service responds without a browser.
- **How it connects:** It calls the Flask container through the mapped local port or the task's reachable address.
- **If removed:** The app still runs, but the documented command-line smoke checks need another HTTP client.

#### Python 3.12 — used
- **Definition:** Programming language and runtime used by the application.
- **What it does:** Runs Flask, the app tests, and the dependency installer inside the image.
- **Why it is used:** The project application and tests are written in Python.
- **How it connects:** CI selects Python 3.12 and the Dockerfile uses the `python:3.12-slim` image.
- **If removed:** The Flask app, tests, and image build cannot run as configured.

#### pip — used
- **Definition:** Python's package installer.
- **What it does:** Installs Flask, SQLAlchemy, psycopg, and pytest into the appropriate environment.
- **Why it is used:** Supplies the libraries required by the app and test suite.
- **How it connects:** Reads `app/requirements.txt` in CI and the Docker build; CI separately installs pytest.
- **If removed:** The required Python packages are not installed, so tests and the containerized app fail to start.

#### Python Package Index (PyPI) — default package source
- **Definition:** Public package index for Python distributions.
- **What it does:** Supplies packages requested by pip when no alternate index is configured.
- **Why it is used:** Provides the Python dependencies needed for the app and tests.
- **How it connects:** pip downloads packages named in `app/requirements.txt` and the separate pytest install from the configured default index.
- **If removed or unreachable:** Fresh dependency installation fails unless packages are available from a cache or alternate package index; already-built images are unaffected.

#### pytest — used in CI
- **Definition:** Python test runner.
- **What it does:** Discovers and runs `app/tests/test_app.py`.
- **Why it is used:** Checks the basic dashboard and health endpoints before building or deploying.
- **How it connects:** CI installs pytest alongside `app/requirements.txt` and runs it from the `app/` directory.
- **If removed:** Automated endpoint checks no longer run; the rest of the workflow's explicit job dependencies would need adjustment.

#### GitHub Action `actions/checkout@v4` — used
- **Definition:** Reusable GitHub Action that checks repository files out onto a runner.
- **What it does:** Makes the source available to subsequent steps.
- **Why it is used:** Tests and builds need the committed app and configuration files.
- **How it connects:** Used in test, build, and publish jobs before commands/actions that consume repository files.
- **If removed:** Those jobs lack the checked-out source.

#### GitHub Action `actions/setup-python@v5` — used
- **Definition:** Reusable action for selecting a Python version on a runner.
- **What it does:** Installs/configures Python 3.12 for the test job.
- **Why it is used:** Keeps CI's Python version aligned with the app's container base version.
- **How it connects:** Precedes pip installation and pytest execution.
- **If removed:** The test job may use an unintended runner Python version or fail if Python is unavailable.

#### GitHub Action `docker/setup-buildx-action@v3` — used
- **Definition:** Action that configures Docker Buildx.
- **What it does:** Prepares the builder for the Docker build step.
- **Why it is used:** Enables the workflow's Buildx-based image creation and caching.
- **How it connects:** Runs before `docker/build-push-action@v6` in the image-build job.
- **If removed:** The build job may not have the configured Buildx builder it expects.

#### GitHub Action `docker/build-push-action@v6` — used
- **Definition:** Action to build container images and optionally push them.
- **What it does:** Builds without pushing in the validation job, then builds and pushes tagged images in the publish job.
- **Why it is used:** Uses one action for both CI build verification and ECR publishing.
- **How it connects:** Uses `app/` as its context, Buildx for building, and ECR login output for publish tags.
- **If removed:** The workflow cannot create or publish the application image.

#### GitHub Action `aws-actions/configure-aws-credentials@v6.3.0` — used
- **Definition:** Action that configures AWS credentials in a GitHub Actions job.
- **What it does:** Assumes the configured role using the workflow's OIDC token and sets the AWS region.
- **Why it is used:** Provides short-lived credentials for AWS deployment without static access keys.
- **How it connects:** Uses repository variable `AWS_ROLE_ARN` and AWS IAM trust, then enables subsequent AWS/ECR steps.
- **If removed:** The publish job cannot authenticate to AWS with its current setup.

#### GitHub Action `aws-actions/amazon-ecr-login@v2` — used
- **Definition:** Action that authenticates Docker to Amazon ECR.
- **What it does:** Logs the runner's Docker client into the registry and exposes the registry address.
- **Why it is used:** The build action needs registry authentication to push private images.
- **How it connects:** Uses the AWS credentials configured by the prior OIDC action; its output is used in image tags.
- **If removed:** The workflow cannot push the image to the private ECR repository as configured.

#### GitHub Action `aws-actions/amazon-ecs-render-task-definition@v1` — used
- **Definition:** Action that creates a task-definition file with an updated container image.
- **What it does:** Replaces the named container image in `ecs/task-definition.json`.
- **Why it is used:** Binds a deployment to the image built for that commit without hand-editing the checked-in template.
- **How it connects:** Takes the ECR SHA-tagged image and outputs the rendered task definition for the deploy action.
- **If removed:** The workflow has no configured step to inject the newly published image into the task definition.

#### GitHub Action `aws-actions/amazon-ecs-deploy-task-definition@v2` — used
- **Definition:** Action that registers a task definition and updates an ECS service.
- **What it does:** Deploys the rendered definition to the configured cluster and service.
- **Why it is used:** Automates the last step from published image to running ECS revision.
- **How it connects:** Consumes the renderer output and targets `aws-cloud-dashboard-cluster` / `aws-cloud-dashboard-service`.
- **If removed:** New images can be published to ECR, but the ECS service will not be updated automatically.

### Application libraries and database software

#### Flask — used
- **Definition:** Lightweight Python web framework.
- **What it does:** Defines the dashboard, health, and deployments HTTP routes.
- **Why it is used:** Provides a small, straightforward HTTP app for demonstrating a containerized service.
- **How it connects:** Runs in Python inside the Docker image; Docker/Compose or ECS exposes port 5000.
- **If removed:** The app's routes and HTTP server no longer work without replacement framework code.

#### SQLAlchemy — used
- **Definition:** Python SQL toolkit and database connectivity library.
- **What it does:** Creates the database engine and executes the SQL query for `/deployments`.
- **Why it is used:** Provides a structured database connection/query interface from Flask.
- **How it connects:** Builds a PostgreSQL connection using environment settings and delegates wire communication to psycopg.
- **If removed:** The database-backed route cannot create its engine or execute its query; the health and home routes are otherwise independent.

#### Psycopg (`psycopg[binary]`) — used
- **Definition:** PostgreSQL database adapter for Python; the `binary` extra supplies packaged native components.
- **What it does:** Provides the PostgreSQL driver used by SQLAlchemy's `postgresql+psycopg` URL.
- **Why it is used:** Enables the Python app to communicate with the PostgreSQL database.
- **How it connects:** SQLAlchemy calls the adapter, which connects to the Postgres service configured through DB environment variables.
- **If removed:** PostgreSQL connections and `/deployments` fail; routes not using the database may still respond.

#### PostgreSQL 16 — used locally
- **Definition:** Relational database server.
- **What it does:** Stores the local `deployments` table and sample row.
- **Why it is used:** Demonstrates app-to-database integration in Docker Compose.
- **How it connects:** Compose starts the `postgres:16` image, initializes it with `db/init.sql`, and gives Flask its service hostname and credentials.
- **If removed:** Local `/deployments` cannot return database data; the current ECS task is already configured without PostgreSQL.

#### Python standard-library module `os` — used
- **Definition:** Python module for interacting with the operating system.
- **What it does:** Reads the database configuration from environment variables in `app/app.py`.
- **Why it is used:** Allows DB settings to vary by environment without hard-coding them.
- **How it connects:** Compose sets variables that `os.getenv` reads; ECS would need to provide appropriate settings for a cloud database.
- **If removed:** The app's environment-based database configuration breaks unless replaced.

#### Python standard-library module `sys` — used
- **Definition:** Python module exposing interpreter/runtime configuration.
- **What it does:** Adds the application directory to the test process's import path.
- **Why it is used:** Lets `app/tests/test_app.py` import `app.py` when pytest starts in the app directory.
- **How it connects:** Used with `pathlib` in the test file before importing Flask's app object.
- **If removed:** The current test import setup fails unless the test invocation or import configuration changes.

#### Python standard-library module `pathlib` — used
- **Definition:** Python module for object-oriented filesystem paths.
- **What it does:** Finds the app directory relative to `test_app.py`.
- **Why it is used:** Computes the import path without depending on the runner's absolute checkout location.
- **How it connects:** Supplies the path inserted into `sys.path` by the test file.
- **If removed:** The current test import setup fails unless replaced with another path calculation.
