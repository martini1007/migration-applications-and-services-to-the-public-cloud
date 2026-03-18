# Migration of Applications and Services to Public Cloud (AWS)

Production-like cloud infrastructure project presenting Infrastructure as Code, CI/CD automation, monitoring, and security.


---

## Project Overview

This project demonstrates a complete migration of applications and services to AWS cloud, including:

- Cloud infrastructure (AWS EC2, VPC, IAM, S3, DynamoDB)
- Infrastructure as Code using Terraform
- Automated CI/CD pipeline (GitLab CI)
- Containerized services (Docker, Docker Compose)
- Identity & Access Management (Authentik)
- Reverse proxy & routing (Traefik)
- Internal DNS (Technitium DNS)
- Monitoring & logging stack:
  - Prometheus
  - Grafana
  - Loki
  - Promtail
- Secure networking (Tailscale VPN)

The project simulates a real-world DevOps environment used in enterprise systems.

---

## Architecture


### Key design decisions

- Private EC2 instance (no public IP)
- Access only via:
  - Tailscale VPN
  - AWS SSM
- Reverse proxy (Traefik) exposing services via domain routing
- Persistent storage using encrypted EBS volumes
- Full observability stack (metrics + logs)

---

## CI/CD Pipeline (GitLab)

CI/CD is implemented in GitLab — not GitHub.

Pipeline defined in `.gitlab-ci.yml` includes:

### Lint Stage

- Terraform linting (`tflint`)
- Security scanning (`tfsec`)
- Dockerfile validation (`hadolint`)
- Bash scripts validation (`shellcheck`)
- YAML validation (`yamllint`)

### Build Stage

- Docker image build (JupyterHub)
- Docker Compose validation

### Terraform Stage

- `validate`
- `plan`
- `apply`

### Deployment Stage

- Deployment via AWS SSM
- Remote execution on EC2
- Automatic `docker compose up`

### Destroy Stage

Full infrastructure teardown script:

```bash
./scripts/destroying_machine.sh
```

---

## Project Structure

```
.
├── terraform_final/             # AWS infrastructure (Terraform)
├── scripts/                     # Automation & cleanup scripts
├── monitoring/                  # Monitoring stack configs
│   ├── prometheus/
│   ├── grafana/
│   ├── loki/
│   └── promtail/
├── docker-compose.yml           # Main services orchestration
├── Dockerfile.jupyterhub        # Custom JupyterHub image
├── .gitlab-ci.yml               # CI/CD pipeline (GitLab)
├── .env.example                 # Example environment variables
├── .gitignore                   # Sensitive files excluded
└── README.md
```

---

## Services

### Core services

- JupyterHub → multi-user notebook environment
- Authentik → authentication & SSO
- Traefik → reverse proxy + routing
- Technitium DNS → internal DNS server

### Monitoring stack

- Prometheus → metrics collection
- Grafana → visualization
- Loki → logs aggregation
- Promtail → log collection

---

## Local Usage (Development)

### 1. Clone repository

```bash
git clone <repo-url>
cd <repo>
```

### 2. Prepare environment

```bash
cp .env.example .env
```

Fill required values manually.

### 3. Run services

```bash
docker compose up -d
```

### 4. Access services

Example endpoints:

- JupyterHub → https://jupyter.local
- Grafana → https://grafana.local
- Traefik dashboard → https://traefik.local

---

## Remote Deployment (AWS)

### Requirements

- AWS account
- Terraform ≥ 1.5
- GitLab CI/CD configured
- IAM permissions
- Tailscale account

### Terraform deployment

```bash
cd terraform_final
terraform init
terraform apply
```

### Deployment flow

```
GitLab CI → Terraform → AWS EC2 → AWS SSM → Docker Compose → Services
```

---

## Configuration

### Environment variables (.env)

Defined in:

```
.env
```

Example:

```env
AUTHENTIK_SECRET_KEY=
AUTHENTIK_CLIENT_ID=
AUTHENTIK_CLIENT_SECRET=
NPM_ADMIN_EMAIL=
GRAFANA_ADMIN_PASSWORD=
INTERNAL_DOMAIN=
```

---

### Terraform variables

Defined in:

```
terraform.tfvars
```

Example:

```hcl
region = "eu-central-1"
instance_type = "t3.large"
allowed_ssh_cidr = "1.2.3.4/32"
```

---

### Sensitive data

The following files are intentionally NOT included:

- `.env`
- `terraform.tfvars`
- `*.tfstate`

---

## Why commit history was removed?

This repository contains a clean public version of the project.

### Reason

Previous commits contained:

- API keys
- passwords
- infrastructure secrets

### Actions taken

- history removed
- secrets rotated
- repository reinitialized

---

## Why GitLab instead of GitHub?

The original project is hosted on GitLab because:

- CI/CD pipeline is fully implemented in GitLab
- uses GitLab-specific features:
  - pipelines
  - artifacts
  - environments
  - variables

GitHub version is portfolio showcase only.

---

## Can this project be fully tested on GitHub?

### Not fully

Because:

- GitHub does not include GitLab CI/CD pipeline
- AWS deployment depends on GitLab variables

### What can be tested

- Docker Compose locally
- Terraform locally
- Monitoring stack
- Application services

---

## Monitoring

Prometheus collects metrics from:

- Node exporter
- cAdvisor
- PostgreSQL exporter
- Loki
- Prometheus itself

### Example alerts

- InstanceDown
- HighCPU usage
- LowDiskSpace
- Container restart issues

---

## Security

Implemented mechanisms:

- Private EC2 (no public exposure)
- Access via:
  - Tailscale VPN
  - AWS SSM
- IAM roles & policies
- Encrypted EBS volumes
- Terraform backend encryption (S3 + DynamoDB)
- Firewall (UFW)
- Fail2Ban

---

## Infrastructure Cleanup

```bash
./scripts/destroying_machine.sh
```

Removes:

- EC2
- NAT Gateway
- Security Groups
- IAM roles
- S3 backend (optional)
- DynamoDB locks

---

## Screenshots

![Authentik Login](docs/authentik_login.png)
![Jupyterhub Login ](docs/jupyterhub_login.png)
![Jupyter Session](docs/jupyterhub_session.png)
![Pipeline](docs/gitlab_pipeline.png)
![Grafana](docs/grafana.png)
![Docker Compose](docs/docker_compose.png)

---

## Key Features

- Infrastructure as Code (Terraform)
- Fully automated CI/CD
- Zero manual deployment
- Secure networking (Tailscale)
- Observability (metrics + logs)
- Production-like architecture