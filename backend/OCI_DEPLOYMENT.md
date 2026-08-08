# ☁️ Deploying NithConnect Backend on Oracle Cloud Infrastructure (OCI)

This guide walks you through migrating and running the **NithConnect Result API Backend** (`nith-result-api`) and PostgreSQL database on **Oracle Cloud Infrastructure (OCI)** using OCI Always Free Compute instances.

---

## 🚀 Why Oracle Cloud vs. Render?

| Feature | Render (Free Tier) | Oracle Cloud (Always Free) |
| :--- | :--- | :--- |
| **Availability** | Spins down after 15 mins (Cold starts) | **24/7 Always-On (Zero cold starts)** |
| **RAM** | 512 MB RAM limit | **Up to 24 GB RAM (Ampere A1) / 1 GB (AMD)** |
| **CPU** | Shared OCPU | **Up to 4 OCPUs (ARM) / 1 OCPU (AMD)** |
| **Database** | Free DB expires after 90 days | **Permanent self-hosted PostgreSQL database** |

---

## 🛠️ Step 1: Create an OCI Compute Instance

1. Log into your [Oracle Cloud Console](https://cloud.oracle.com/).
2. Navigate to **Compute** > **Instances** and click **Create Instance**.
3. **Name**: `nith-backend-server`
4. **Image**: Select **Ubuntu 22.04 LTS** or **Ubuntu 24.04 LTS** (recommended) or **Oracle Linux 9**.
5. **Shape**:
   - **Recommended (Always Free)**: `VM.Standard.A1.Flex` (ARM - Ampere) with 2–4 OCPUs and 12–24 GB RAM.
   - **Alternative**: `VM.Standard.E2.1.Micro` (x86 - AMD) with 1 OCPU and 1 GB RAM.
6. **Networking**: Select your default Virtual Cloud Network (VCN) and public subnet. Assign a public IPv4 address.
7. **SSH Keys**: Download/Save your private SSH key (`ssh-key.key`).
8. Click **Create**.

---

## 🔓 Step 2: Open Ingress Ports in OCI Security List

By default, OCI blocks incoming network traffic. You must open port **3000** (or **80** / **443**):

1. Go to **Networking** > **Virtual Cloud Networks**.
2. Click your VCN name, then click **Security Lists** > **Default Security List for...**
3. Click **Add Ingress Rules**:
   - **Source CIDR**: `0.0.0.0/0`
   - **IP Protocol**: `TCP`
   - **Destination Port Range**: `3000, 80, 443`
   - **Description**: `NithConnect Backend API Ports`
4. Click **Add Ingress Rules**.

---

## 📥 Step 3: Connect to your Server & Run Deployment Script

1. Open your terminal and SSH into your OCI instance:
   ```bash
   ssh -i /path/to/your/ssh-key.key ubuntu@<YOUR_OCI_PUBLIC_IP>
   ```

2. Clone your repository or upload the `backend` folder:
   ```bash
   git clone <YOUR_GIT_REPO_URL>
   cd "All In One/backend"
   ```

3. Run the automated OCI deployment script:
   ```bash
   chmod +x deploy-oci.sh
   ./deploy-oci.sh
   ```

This script will automatically:
- Install Docker & Docker Compose
- Configure OS firewall (`iptables` / `ufw`) for incoming traffic
- Generate a secure `.env` file with PostgreSQL credentials
- Build and boot up the containers in detached mode

---

## 📱 Step 4: Update Flutter App Endpoint

Once deployed, update the `_baseUrl` in [lib/features/college/result_api_service.dart](file:///home/gulshan/Projects/All%20In%20One/lib/features/college/result_api_service.dart):

```dart
// Replace <YOUR_OCI_PUBLIC_IP> with your Oracle Cloud Public IP Address
static const String _baseUrl = 'http://<YOUR_OCI_PUBLIC_IP>:3000/api/results';
```

---

## 🔒 Optional Step 5: Enable Free HTTPS (SSL) with Caddy

If you point a domain name (e.g. `api.nithconnect.com`) to your OCI Public IP:

1. Edit `.env` inside the `backend` folder:
   ```env
   DOMAIN_NAME=api.nithconnect.com
   ```
2. Start the Caddy SSL profile:
   ```bash
   docker compose --profile ssl up -d
   ```
3. Update `_baseUrl` in Flutter app:
   ```dart
   static const String _baseUrl = 'https://api.nithconnect.com/api/results';
   ```

---

## 🔍 Helpful Commands for Server Maintenance

- **View live API logs**:
  ```bash
  docker compose logs -f api
  ```
- **Check container status**:
  ```bash
  docker compose ps
  ```
- **Restart backend service**:
  ```bash
  docker compose restart api
  ```
- **Stop all services**:
  ```bash
  docker compose down
  ```
