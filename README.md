# ☁️ Cloud Cost Monitoring & Auto‑Shutdown System

[![Build Status](https://img.shields.io/badge/build-passing-brightgreen)](https://example.com/build)
[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
[![Terraform](https://img.shields.io/badge/Terraform-~1.0-purple)](https://www.terraform.io/)
[![Python](https://img.shields.io/badge/Python-3.9-blue)](https://www.python.org/)

An end‑to‑end reference implementation to **detect and shut down unused AWS resources** and **monitor costs** in Grafana. This system helps you slash cloud waste by automatically stopping services outside of business hours and cleaning up orphaned resources.

> [!IMPORTANT]
> This project is opt‑in, tag‑driven, and ships with **`DRY_RUN=true`** by default for safety. No resources will be changed until you are ready.

---

## 🏛️ High-Level Architecture

The system uses a combination of serverless functions, infrastructure-as-code, and configuration management to create a robust and automated cost-saving pipeline.



```mermaid
graph TD
    subgraph "CI/CD Pipeline"
        Jenkins[🤖 Jenkins]
    end

    subgraph "Provisioning & Configuration"
        Terraform[🏗️ Terraform]
        Ansible[⚙️ Ansible]
    end

    subgraph "AWS Environment"
        EventBridge[⏰ EventBridge (Scheduler)]
        Lambda[λ Lambda (Python)]
        SNS[📧 SNS (Notifications)]
        Grafana[📊 Grafana on EC2]
    end

    subgraph "Target AWS Resources"
        EC2[💻 EC2 Instances]
        RDS[🗃️ RDS Instances]
        EBS[💾 EBS Volumes]
        EIP[📍 Elastic IPs]
        S3[🪣 S3 Buckets]
    end

    Jenkins --> Terraform & Ansible

    Terraform -- Provisions --> EventBridge & Lambda & SNS & Grafana
    Ansible -- Configures --> Grafana

    EventBridge -- Triggers Nightly --> Lambda
    Lambda -- Scans & Acts On --> EC2 & RDS & EBS & EIP & S3
    Lambda -- Sends Report --> SNS
    Grafana -- Monitors Costs & Usage --> EC2 & RDS
```

---

## 🎯 What It Targets

The Lambda function scans for specific resources and applies cost-saving actions based on tags and state.

- ✅ **EC2 Instances**: Stops instances tagged with `AutoStop=true`.
- ✅ **RDS Instances**: Stops single-AZ DB instances tagged with `AutoStop=true`.
- ✅ **EBS Volumes**: Snapshots and deletes unattached volumes older than 7 days (optional, disabled by default).
- ✅ **Elastic IPs**: Releases unassociated EIPs (optional, disabled by default).
- ✅ **S3 Buckets**: Applies a lifecycle rule to transition objects to lower-cost storage tiers for buckets tagged `S3Lifecycle=enabled`. No data is deleted.

---

## 🚀 Quick Start

Follow these steps to get the system up and running in your AWS account.

1.  **Create S3 Bucket**:

    - Create an S3 bucket for Lambda artifacts, or let Terraform create one automatically.

2.  **Configure Credentials**:

    - Set up your AWS credentials locally or in your CI/CD environment. The role needs permissions listed in the IAM section.

3.  **Customize Terraform Variables**:

    - Edit `terraform/terraform.tfvars` and provide your `vpc_id`, `subnet_ids`, and the `allowed_cidr` for accessing the Grafana dashboard.

4.  **Deploy with Terraform**:

    ```bash
    cd terraform
    terraform init
    terraform apply -auto-approve
    ```

    > ✨ Note the `grafana_url` and `grafana_admin_password` from the Terraform output.

5.  **Configure Grafana with Ansible**:

    ```bash
    cd ../ansible
    # Update hosts.ini with the Grafana IP from Terraform output
    ansible-playbook -i hosts.ini site.yml
    ```

6.  **Tag Your Resources**:

    - In the AWS Console, add the tag `AutoStop=true` (case-insensitive) to any EC2 or RDS instances you want to be managed.

7.  **Enable Actions**:
    - The first run is a **dry run**. After verifying the SNS notifications, set the `DRY_RUN` environment variable on the Lambda function to `false`.

---

## 🔐 IAM Minimum Permissions

Attach the following policies to the Lambda execution role:

- `AmazonEC2ReadOnlyAccess`
- `AmazonRDSReadOnlyAccess`
- Custom inline policy for actions:
  ```json
  {
    "Version": "2012-10-17",
    "Statement": [
      {
        "Effect": "Allow",
        "Action": [
          "ec2:StopInstances",
          "rds:StopDBInstance",
          "s3:PutLifecycleConfiguration",
          "ec2:CreateSnapshot",
          "ec2:DeleteVolume",
          "ec2:ReleaseAddress"
        ],
        "Resource": "*"
      }
    ]
  }
  ```
- For the Grafana EC2 instance profile: `CloudWatchReadOnlyAccess` and permissions for `AWS/Billing` metrics.

---

## 🛡️ Safety Rails

- **Opt-In by Tag**: Nothing is touched unless it has the `AutoStop=true` tag.
- **Business Hours Aware**: The default schedule runs nightly at 20:00 Asia/Kolkata. You can customize this cron expression.
- **Dry Run by Default**: Verify what the script _would_ do before enabling any destructive actions.
- **Global Override**: Use the tag `ExcludeFromAutoStop=true` on any resource to prevent action.
- **Notifications**: All actions (or proposed actions in dry run) are sent to an SNS topic for review.

---

## 📂 Repo Layout

```
.
├── terraform/        # Infra-as-code for Lambda, roles, schedule, Grafana EC2
├── lambda/           # Python code for auto-shutdown logic
├── ansible/          # Grafana install + dashboard configuration
├── grafana/          # Dashboard JSON definition
└── .jenkins/         # Jenkinsfile for CI/CD pipeline
```

---

## 💣 Destroy

To tear down all resources created by this project, run:

```bash
cd terraform
terraform destroy -auto-approve
```

## 📝 Notes

- The Grafana dashboard includes: EC2 CPU/Network, RDS CPU/Connections, and `AWS/Billing` EstimatedCharges (requires activation in us-east-1).
- Adjust schedules, regions, and IAM policies as needed to fit your environment.
