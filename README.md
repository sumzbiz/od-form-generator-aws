# 🏛️ SKASC On-Duty (OD) Form Generator on AWS

[![AWS](https://img.shields.io/badge/AWS-Cloud-orange?logo=amazon-aws)](https://aws.amazon.com/)
[![Terraform](https://img.shields.io/badge/Terraform-1.5+-purple?logo=terraform)](https://www.terraform.io/)
[![Lambda@Edge](https://img.shields.io/badge/Compute-Lambda%40Edge-red?logo=aws-lambda)](https://aws.amazon.com/lambda/edge/)
[![Amazon CloudFront](https://img.shields.io/badge/CDN-CloudFront-blue?logo=amazon-aws)](https://aws.amazon.com/cloudfront/)
[![Amazon Cognito](https://img.shields.io/badge/Security-Cognito%20User%20Pools-critical?logo=amazon-cognito)](https://aws.amazon.com/cognito/)
![License](https://img.shields.io/badge/License-MIT-green.svg)

> **A production-ready, cloud-native serverless web application engineered and deployed by the AWS Student Builder Group Leader at Sri Krishna Arts and Science College (SKASC) to automate institutional On-Duty (OD) exemption workflows with enterprise-grade edge security.**

---

## 📌 Executive Summary & Motivation

In academic institutions like **Sri Krishna Arts and Science College (SKASC)**, organizing large-scale inter-collegiate technical symposiums, hackathons, seminars, and club activities involves hundreds of student attendees spanning over 20+ distinct departments.

### The Problem
Historically, generating official department-wise **On-Duty (OD) Forms (`SKASC HR 08(01)`)** required:
- Manual filtering of raw Google Form/Excel attendee exports across dozens of academic programs.
- Tedious student roll number and department deciphering from college emails.
- Repetitive copy-pasting into rigid 28-row print templates with strict institutional signature blocks.
- **Hours of administrative overhead** for faculty in-charges and student organizers, resulting in human error and delayed submissions.

### The Cloud-Native Solution
As the **AWS Student Builder Group Leader**, I architected and built this **Serverless OD Form Generator on AWS**. This platform cuts document preparation time from **several hours to less than 30 seconds**, while strictly adhering to the college's standard operating procedures and data privacy standards.

---

## 🏗️ Architecture & Cloud Infrastructure

The application follows the **AWS Well-Architected Framework**, combining edge security, serverless scalability, zero-trust access control, and privacy-first client-side computing:

```
                                      AWS CLOUD ARCHITECTURE
                                     ========================

  [ User / Faculty ]
          │
          │  HTTPS
          ▼
  ┌─────────────────────────────────────────────────────────────────────────────┐
  │                           Amazon CloudFront (CDN)                           │
  │                      Worldwide Low-Latency Edge Network                     │
  └───────┬─────────────────────────────────────────────────────────────┬───────┘
          │ (Viewer Request)                                            │
          ▼                                                             │
  ┌──────────────────────────────┐                                      │
  │   Lambda@Edge (us-east-1)    │                                      │
  │   Zero-Trust Auth Gate       │                                      │
  │  • Validates RS256 ID Token  │                                      │
  │  • Cookie-based Session Mgmt │                                      │
  └───────┬──────────────────────┘                                      │
          │                                                             │
   [Token Valid?]                                                       │
     ├── NO ──▶ Redirect to Cognito Hosted UI ──▶ Amazon Cognito User Pool
     │                                            (Managed Faculty/Admin Directory)
     │                                                    │
     └── YES                                       SSM Parameter Store
          │                                        (Encrypted Auth Config)
          ▼
  ┌─────────────────────────────────────────────────────────────────────────────┐
  │                         Amazon S3 (Private Bucket)                          │
  │            Static Web Assets (HTML5, Vanilla JS, Vendor Bundles)            │
  │             Protected by CloudFront Origin Access Control (OAC)             │
  └─────────────────────────────────────────────────────────────────────────────┘
          │
          ▼
  ┌─────────────────────────────────────────────────────────────────────────────┐
  │                     In-Browser Client-Side Processing                       │
  │     • Attendee Sheet Parsing (SheetJS / CSV / Google Sheets API)            │
  │     • Regex Roll Number & Course Intelligence Extraction                    │
  │     • Instant Multi-Department PDF & Word Generation (jsPDF / JSZip)        │
  │                  *No student PII ever leaves the browser!*                  │
  └─────────────────────────────────────────────────────────────────────────────┘
```

---

## ⚙️ AWS Services & Tech Stack

| AWS Service / Tool | Implementation Details |
|---|---|
| **Amazon CloudFront** | Serves static assets with HTTPS globally using `PriceClass_200` edge locations. |
| **Lambda@Edge** | Intercepts all CloudFront `viewer-request` events (Node.js 20). Enforces token authentication and handles OAuth2 callbacks before any asset is retrieved from the origin. |
| **Amazon S3** | Private origin storage holding the web application. Access is strictly blocked from the public internet and restricted to CloudFront via **Origin Access Control (OAC)**. |
| **Amazon Cognito User Pool** | Central identity provider managing authorized user credentials. Configured with self sign-up disabled (`admin_create_user_only = true`) to prevent unauthorized access. |
| **AWS Systems Manager (SSM)** | Stores decrypted Cognito User Pool IDs, Client Secrets, and domain configurations consumed dynamically by Lambda@Edge containers. |
| **Terraform (IaC)** | 100% reproducible Infrastructure as Code enabling one-click multi-region provisioning and automated teardown. |
| **Client-Side Engine** | Pure JavaScript, [SheetJS](https://sheetjs.com/), [jsPDF](https://github.com/parallax/jsPDF) & AutoTable, and [JSZip](https://stuk.github.io/jszip/) for real-time document rendering. |

---

## 🌟 Key Engineering Highlights

### 1. 🛡️ Zero-Trust Edge Authentication (Lambda@Edge + Cognito)
- Every request hitting CloudFront is evaluated at edge locations worldwide via Lambda@Edge.
- If the `od_id` cookie is missing or invalid, the user is redirected through the Cognito OAuth 2.0 authorization code flow.
- Cryptographic verification uses RS256 public key sets (`jwks.json`) fetched and cached from Cognito IDP.
- Session cookies are strictly configured with `HttpOnly`, `Secure`, and `SameSite=Lax`.

### 2. 🔒 Privacy-by-Design (Zero-Backend Data Transmission)
- Student data is sensitive academic information. Instead of processing spreadsheets on backend servers, **all attendee parsing and document compilation is executed purely inside the user's browser runtime**.
- Student roll numbers, names, and contact details **never traverse AWS backend databases or third-party servers**, ensuring full compliance with student data privacy guidelines.

### 3. 🧠 Smart Institutional Email & Roll Number Parsing
- Automated Regex parser maps SKASC institutional email schemes:
  $$\text{Username: } \underbrace{\text{studentname}}_{\text{Identifier}}\mathbf{24bds061}\text{@skasc.ac.in} \longrightarrow \begin{cases} \textbf{Roll Number:} & \text{24BDS061} \\ \textbf{Year of Joining:} & 2024 \\ \textbf{Degree \& Major:} & \text{B.Sc Data Science} \\ \textbf{Department:} & \text{Cognitive Systems \& DS} \end{cases}$$
- Built-in resolution table allows real-time manual override of unassigned departments, typos, or guest attendees.

### 4. 📄 Exact SKASC HR 08(01) Regulatory Output
- **PDF Export**: Strict 28-row per-page pagination, auto-table borders, merged event purpose, and designated signature blocks for Class Tutor, HOD, and Principal.
- **Word (.docx) Export**: Pre-formatted XML package compressed on the fly with JSZip for faculty who require editable records.

### 5. 💰 Ultra-Low Operational Cost
- Fully serverless architecture leveraging AWS Free Tier limits (CloudFront 1TB transfer, S3 5GB, Cognito 50,000 MAU, Lambda 1M invocations).
- Operating cost for college-scale usage is practically **$0 / month**.

---

## 📂 Repository Structure

```
od-form-generator-aws/
├── README.md                      # Project documentation and architecture guide
├── .gitignore                     # Git ignore rules (prevents tracking tfstate & secrets)
├── infra/                         # Infrastructure as Code (Terraform)
│   ├── main.tf                    # S3, CloudFront, Cognito, IAM & Lambda@Edge definitions
│   ├── variables.tf               # Input variable schemas & validation rules
│   ├── outputs.tf                 # Generated URLs, User Pool IDs & Distribution IDs
│   ├── versions.tf                # Provider versions (AWS ~> 5.80, Archive ~> 2.6)
│   ├── terraform.tfvars.example   # Sample input variables for deployment
│   ├── build/                     # Auto-packaged Lambda@Edge deployment zip
│   └── lambda/
│       └── index.js               # Lambda@Edge edge auth handler (Node.js 20)
└── site/                          # Client-side single page application
    ├── index.html                 # Core application UI, parser & document generator
    └── vendor/                    # Local vendor libraries (no CDN dependencies)
        ├── jspdf.umd.min.js
        ├── jspdf.plugin.autotable.min.js
        ├── jszip.min.js
        └── xlsx.full.min.js
```

---

## 🚀 Quickstart & Deployment Guide

### Prerequisites
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) configured with administrative privileges (`aws configure`).
- [Terraform](https://developer.hashicorp.com/terraform/downloads) `>= 1.5.0` installed.

### 1. Clone the Repository
```bash
git clone https://github.com/sumzbiz/od-form-generator-aws.git
cd od-form-generator-aws
```

### 2. Configure Deployment Variables
Navigate to the `infra/` directory and create your `terraform.tfvars`:
```bash
cd infra
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` with your settings:
```hcl
# Authorized email addresses permitted to sign in
users = [
  "student.lead@skasc.ac.in",
  "faculty.incharge@skasc.ac.in",
]

# Region for S3, Cognito and SSM parameters (ap-south-1 = Mumbai)
aws_region    = "ap-south-1"

# Duration of user session in hours (1-24)
session_hours = 12
```

### 3. Initialize & Deploy Infrastructure
```bash
terraform init
terraform apply
```

> **Note on Lambda@Edge:** Lambda@Edge functions must be deployed in `us-east-1` (N. Virginia) per AWS requirements, which Terraform handles automatically via an internal aliased provider. CloudFront distribution rollout takes approximately 5–7 minutes.

At the conclusion of `terraform apply`, Terraform prints your live endpoint:
```
Outputs:
bucket_name     = "od-form-generator-site-xxxxxxxx"
distribution_id = "E1ABCDEFGH2IJK"
sign_in_domain  = "https://od-form-generator-xxxxxxxx.auth.ap-south-1.amazoncognito.com"
site_url        = "https://d1abcd2efgh.cloudfront.net"
user_pool_id    = "ap-south-1_xxxxxxxxx"
```

---

## 🛠️ Operational Tasks & Administration

### Adding or Removing Authorized Users
To add or revoke user access:
1. Update the `users` list in `infra/terraform.tfvars`.
2. Run `terraform apply`.

Alternatively, manage users in real-time via AWS CLI:
```bash
# Add a new faculty member with a permanent password:
aws cognito-idp admin-create-user \
  --user-pool-id "<USER_POOL_ID>" \
  --username "newfaculty@skasc.ac.in" \
  --user-attributes Name=email,Value=newfaculty@skasc.ac.in Name=email_verified,Value=true \
  --message-action SUPPRESS

aws cognito-idp admin-set-user-password \
  --user-pool-id "<USER_POOL_ID>" \
  --username "newfaculty@skasc.ac.in" \
  --password "TemporarySecurePassword#123" \
  --permanent
```

### Updating Frontend & Invalidating CloudFront Cache
Whenever you modify `site/index.html` or assets:
```bash
cd infra
terraform apply
aws cloudfront create-invalidation \
  --distribution-id "$(terraform output -raw distribution_id)" \
  --paths "/*"
```

### Clean Teardown
To remove all AWS resources created by the project:
```bash
cd infra
terraform destroy
```
*(Note: CloudFront and Lambda@Edge function replicas take up to an hour to deactivate across global edge nodes before the Lambda function can be permanently deleted).*

---

## 👨‍💻 Built with Pride

**Architected & Developed by:**
**AWS Student Builder Group Leader**
*Sri Krishna Arts and Science College (SKASC), Coimbatore, Tamil Nadu, India*

- 🌐 **Mission**: Empowering students and academic institutions through scalable, secure, and cost-efficient cloud computing solutions on Amazon Web Services.
- 💡 **Community**: Active leader in student cloud literacy, hands-on AWS workshops, and institutional digital transformation.

---

## 📜 License

This project is open-source under the MIT License.
Feel free to fork, adapt, and deploy for your own institution or organization!
