# OpenShift Backup & Restore Framework

A centralized backup framework for OpenShift that collects cluster and namespace resources, packages them into compressed archives, and streams backups directly to a remote server over SSH.

Designed for reliable backup execution, integrity verification, and disaster recovery preparation.

## 🚀 Key Features

- **Direct SSH Streaming** – Transfers backups without storing archives locally.
- **Cluster & Namespace Backup** – Collects cluster-wide and application-specific resources.
- **Automated Execution** – Supports manual and scheduled Cron-based backups.
- **Integrity Verification** – Validates TAR.GZ archives and SHA256 checksums.
- **Atomic Publication** – Uses remote staging before publishing completed backups.
- **Backup Metadata** – Generates execution reports and metadata.
- **Concurrency Protection** – Uses `flock` to prevent overlapping executions.

## 🏗️ Architecture

| Server | Hostname | IP Address | Role |
|---|---|---|---|
| Server 1 | helper | Source server | Backup execution |
| Server 2 | Desk-20 | 192.168.1.204 | Backup storage |

**Backup destination:**
```text
/home/bandaru/backup/OpenShift/
```

### Backup Workflow

```text
OpenShift Cluster
       |
       v
Resource Collection
       |
       v
TAR.GZ Generation
       |
       v
Direct SSH Streaming
       |
       v
Remote Staging
       |
       v
Archive & SHA256 Verification
       |
       v
Atomic Publication
       |
       v
Remote Backup Storage
```

## 📁 Project Structure

| File | Description |
|---|---|
| `openshift-backup.sh` | Main backup execution script |
| `openshift-backup.conf` | Backup configuration |
| `README.md` | Installation and usage guide |
| `RESTORE.md` | Disaster recovery instructions |
| `TROUBLESHOOTING.md` | Troubleshooting guide |

Each successful backup generates:

- `<BACKUP_ID>.tar.gz` – Backup archive
- `<BACKUP_ID>.tar.gz.sha256` – SHA256 checksum
- `metadata.json` – Backup metadata
- `backup-report.txt` – Execution report

## ⚙️ Installation

All backup components are installed on **Server 1 (helper)**.

### 1. Create Directories

```bash
sudo mkdir -p /etc/openshift-backup
sudo mkdir -p /opt/openshift-backup
sudo mkdir -p /var/log/openshift-backup
sudo mkdir -p /var/lock
```

### 2. Install Backup Script

```bash
sudo install -m 700 openshift-backup.sh \
/usr/local/bin/openshift-backup.sh
```

### 3. Install Configuration

```bash
sudo install -m 600 openshift-backup.conf \
/etc/openshift-backup/openshift-backup.conf
```

### 4. Install Documentation

```bash
sudo install -m 644 README.md RESTORE.md TROUBLESHOOTING.md \
/opt/openshift-backup/
```

## 🔧 Configuration

Edit the configuration file:

```bash
sudo vi /etc/openshift-backup/openshift-backup.conf
```

Verify the following settings:

```bash
SOURCE_HOST="helper"

KUBECONFIG="/root/ocp01/ocp4-helpernode/ocp/auth/kubeconfig"

REMOTE_HOST="192.168.1.204"
REMOTE_USER="bandaru"
REMOTE_BASE="/home/bandaru/backup/OpenShift"

SSH_KEY="/root/.ssh/backup_ed25519"

MANAGEMENT_NAMESPACE="praveen-cp4i"
PORTAL_NAMESPACE="praveen-cp4i"
ANALYTICS_NAMESPACE="praveen-cp4i"
GATEWAY_NAMESPACE="praveen-cp4i"
```

**Required streaming settings:**

```bash
DIRECT_REMOTE_STORAGE="true"
STREAMING_ENABLED="true"
REMOTE_STAGING_ENABLED="true"
REMOTE_CHECKSUM_VERIFY="true"
REMOTE_ARCHIVE_ENABLED="true"
```

Validate configuration and OpenShift connectivity:

```bash
sudo bash -n /etc/openshift-backup/openshift-backup.conf

oc whoami
oc get nodes
```

## 🔐 SSH Connectivity

On **Server 2 (Desk-20)**:

```bash
mkdir -p /home/bandaru/backup/OpenShift
chmod 700 /home/bandaru/backup/OpenShift
```

On **Server 1 (helper)**, verify SSH connectivity:

```bash
ssh -i /root/.ssh/backup_ed25519 \
bandaru@192.168.1.204 \
'hostname && df -h /home/bandaru/backup'
```

Expected hostname:

```text
Desk-20
```

SSH key authentication and host-key verification must work before starting backups.

## 💾 Backup Execution

Execute all backup commands on **Server 1 (helper)**.

### Complete Cluster Backup

```bash
/usr/local/bin/openshift-backup.sh all manual
```

### Individual Component Backups

```bash
/usr/local/bin/openshift-backup.sh management manual
/usr/local/bin/openshift-backup.sh portal manual
/usr/local/bin/openshift-backup.sh analytics manual
/usr/local/bin/openshift-backup.sh gateway manual
/usr/local/bin/openshift-backup.sh shared manual
```

### Execution Workflow

The script automatically:

1. Validates configuration and dependencies.
2. Verifies OpenShift authentication.
3. Checks remote SSH connectivity.
4. Generates a unique Backup ID.
5. Creates a remote staging directory.
6. Collects cluster and namespace resources.
7. Collects API Connect inventory.
8. Streams the TAR.GZ archive directly to Server 2.
9. Generates metadata and execution reports.
10. Verifies archive integrity and SHA256 checksum.
11. Publishes the completed backup.

**Important:** Backup archives and payloads are not stored locally on Server 1.

## ⏰ Automated Backups (Cron)

After successfully validating manual backups, configure daily automation.

### 1. Edit Root Cron

```bash
sudo crontab -e
```

### 2. Schedule Daily Backup at 1:00 AM

```cron
0 1 * * * /usr/local/bin/openshift-backup.sh all automated
```

### 3. Verify Cron

```bash
sudo crontab -l
sudo systemctl status crond
```

### 4. Monitor Execution Logs

```bash
ls -lah /var/log/openshift-backup/all/
```

Manual and automated executions use the same backup workflow.

## 📦 Backup Storage Structure

All completed backups are stored on Server 2.

```text
/home/bandaru/backup/OpenShift/
│
├── 20261215_103731/
│   ├── 20261215_103731.tar.gz
│   ├── 20261215_103731.tar.gz.sha256
│   ├── metadata.json
│   └── backup-report.txt
│
└── NEXT_BACKUP_ID/
    ├── NEXT_BACKUP_ID.tar.gz
    ├── NEXT_BACKUP_ID.tar.gz.sha256
    ├── metadata.json
    └── backup-report.txt
```

Each execution generates a unique timestamp-based Backup ID.

## ✅ Backup Verification

Run the following commands on Server 2.

### 1. Navigate to Backup Directory

```bash
cd /home/bandaru/backup/OpenShift/<BACKUP_ID>
```

### 2. List Backup Files

```bash
ls -lh
```

### 3. Verify Archive Integrity

```bash
tar -tzf <BACKUP_ID>.tar.gz >/dev/null
```

### 4. Verify SHA256 Checksum

```bash
sha256sum -c <BACKUP_ID>.tar.gz.sha256
```

### 5. Inspect Backup Metadata and Report

```bash
cat metadata.json
cat backup-report.txt
```

## 📊 Execution Status

| Exit Code | Status | Description |
|---|---|---|
| `0` | SUCCESS | Backup completed without reported warnings |
| `1` | FAILED | Critical execution failure |
| `2` | PARTIAL_SUCCESS | Backup completed with warnings or incomplete application integration |

**Note:** Review all `PARTIAL_SUCCESS` backups before considering them suitable for recovery.

## ⚠️ Backup Limitations

The current framework primarily protects OpenShift configuration and Kubernetes resource definitions.

The following require separate implementation and validation:

- IBM API Connect native backups.
- Management, Portal and Analytics application data.
- Gateway recovery.
- Persistent application data.
- ODF and object storage.
- etcd and control-plane recovery.
- Certificates and encryption keys.

**Important:** Kubernetes YAML exports alone do not guarantee complete application recovery.

Automatic backup retention and deletion are currently disabled.

## 🔄 Disaster Recovery

Refer to the following documentation for recovery procedures:

| Document | Purpose |
|---|---|
| `RESTORE.md` | Backup restoration and disaster recovery |
| `TROUBLESHOOTING.md` | Common issues and troubleshooting |

Always verify archive integrity and application recovery requirements before performing restoration.

## 📋 Operational Checklist

| Activity | Frequency |
|---|---|
| Manual backup validation | Before enabling automation |
| Automated backup execution | Daily at 1:00 AM |
| Archive integrity verification | After backup execution |
| Remote storage monitoring | Regularly |
| Backup report inspection | After execution |
| Application backup validation | As per recovery policy |
| Disaster recovery testing | Periodically |

---

## 🎯 Important

A successfully generated and transferred backup archive does not guarantee complete application recoverability.

A reliable disaster recovery strategy requires:

- Application-native backups.
- Persistent data protection.
- Verified backup integrity.
- Regularly tested restoration procedures.

**Backup successfully. Verify regularly. Restore confidently.**
