OpenShift Backup and Restore Framework
1. Project Overview

A centralized OpenShift backup framework that collects cluster and namespace resources and streams backup archives directly to a remote backup server.

Key features:

Direct SSH streaming (no local archive storage).
Cluster-wide and namespace resource collection.
Timestamp-based backup identification.
TAR.GZ archive generation.
SHA256 checksum verification.
Remote staging and atomic publication.
Manual and Cron-based execution.
Execution logs, metadata and backup reports.
2. Infrastructure
Property	Server 1	Server 2
Hostname	helper	Desk-20
IP	Source server	192.168.1.204
User	root	bandaru
Purpose	Backup execution	Backup storage

Remote backup directory:

text
/home/bandaru/backup/OpenShift/

Architecture
text
SERVER 1: helper
       |
       v
openshift-backup.sh
       |
       v
OpenShift Cluster
       |
       v
Resource Collection
       |
       v
TAR.GZ Streaming
       |
       v
SSH Direct Transfer
       |
       v
SHA256 Verification
       |
       v
SERVER 2: Desk-20
       |
       v
/home/bandaru/backup/OpenShift/
       |
       +-- BACKUP_ID_1/
       +-- BACKUP_ID_2/
       +-- BACKUP_ID_3/

3. Project Files
File	Description
openshift-backup.sh	Main backup execution script
openshift-backup.conf	Backup configuration
README.md	Installation and usage guide
RESTORE.md	Disaster recovery instructions
TROUBLESHOOTING.md	Troubleshooting guide
backup-report.txt	Generated execution report
metadata.json	Generated backup metadata
4. Installation

All backup execution components are installed on Server 1 (helper).

Step 1: Create directories
bash
sudo mkdir -p /etc/openshift-backup
sudo mkdir -p /opt/openshift-backup
sudo mkdir -p /var/log/openshift-backup
sudo mkdir -p /var/lock

Step 2: Install the script
bash
sudo install -m 700 openshift-backup.sh \
/usr/local/bin/openshift-backup.sh

Step 3: Install configuration
bash
sudo install -m 600 openshift-backup.conf \
/etc/openshift-backup/openshift-backup.conf

Step 4: Install documentation
bash
sudo install -m 644 README.md RESTORE.md TROUBLESHOOTING.md \
/opt/openshift-backup/

5. Configuration

Edit:

bash
sudo vi /etc/openshift-backup/openshift-backup.conf


Verify the following settings:

bash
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


The direct remote streaming configuration must remain enabled:

bash
DIRECT_REMOTE_STORAGE="true"
STREAMING_ENABLED="true"
REMOTE_STAGING_ENABLED="true"
REMOTE_CHECKSUM_VERIFY="true"
REMOTE_ARCHIVE_ENABLED="true"

Verify configuration
bash
sudo bash -n /etc/openshift-backup/openshift-backup.conf

oc whoami

oc get nodes

6. SSH Connectivity

On Server 2, ensure the destination exists:

bash
mkdir -p /home/bandaru/backup/OpenShift

chmod 700 /home/bandaru/backup/OpenShift


On Server 1, test SSH connectivity:

bash
ssh -i /root/.ssh/backup_ed25519 \
bandaru@192.168.1.204 \
'hostname && df -h /home/bandaru/backup'


Expected hostname:

text
Desk-20


SSH key authentication and host-key verification must work before executing backups.

7. Manual Backup Execution

Execute backups directly on Server 1.

Complete cluster backup
bash
/usr/local/bin/openshift-backup.sh all manual

Individual components
bash
/usr/local/bin/openshift-backup.sh management manual

/usr/local/bin/openshift-backup.sh portal manual

/usr/local/bin/openshift-backup.sh analytics manual

/usr/local/bin/openshift-backup.sh gateway manual

/usr/local/bin/openshift-backup.sh shared manual

Execution workflow

The script automatically:

Validates configuration and dependencies.
Verifies OpenShift authentication.
Checks Server 2 connectivity.
Creates a unique Backup ID.
Creates a remote staging directory.
Collects cluster resources.
Collects namespace resources.
Collects API Connect inventory.
Streams the TAR.GZ archive directly to Server 2.
Generates metadata and execution reports.
Validates archive integrity.
Generates and verifies SHA256.
Publishes the completed backup directory.

No local backup archive or payload is stored on Server 1.

8. Automated Backup Using Cron

After successfully testing manual execution, configure daily automation.

Step 1: Open root Cron
bash
sudo crontab -e

Step 2: Configure daily backup at 1:00 AM
cron
0 1 * * * /usr/local/bin/openshift-backup.sh all automated

Step 3: Verify Cron configuration
bash
sudo crontab -l

sudo systemctl status crond

Step 4: Monitor automated execution
bash
ls -lah /var/log/openshift-backup/all/


The script uses flock to prevent overlapping backup executions.

Note: Cron automation executes the same backup workflow as manual execution. It does not require a separate backup script.

9. Backup Destination Structure

All completed backups are stored on Server 2.

text
/home/bandaru/backup/OpenShift/
|
+-- 20261215_103731/
|   |
|   +-- 20261215_103731.tar.gz
|   +-- 20261215_103731.tar.gz.sha256
|   +-- metadata.json
|   +-- backup-report.txt
|
+-- NEXT_BACKUP_ID/
    |
    +-- NEXT_BACKUP_ID.tar.gz
    +-- NEXT_BACKUP_ID.tar.gz.sha256
    +-- metadata.json
    +-- backup-report.txt


Each execution generates a unique timestamp-based Backup ID.

10. Backup Verification

On Server 2:

bash
cd /home/bandaru/backup/OpenShift/<BACKUP_ID>


List backup files:

bash
ls -lh


Verify archive integrity:

bash
tar -tzf <BACKUP_ID>.tar.gz >/dev/null


Verify SHA256:

bash
sha256sum -c <BACKUP_ID>.tar.gz.sha256


Inspect metadata:

bash
cat metadata.json


Inspect execution report:

bash
cat backup-report.txt

11. Execution Status
Exit Code	Status	Description
0	SUCCESS	Backup completed without reported warnings
1	FAILED	Critical execution failure
2	PARTIAL_SUCCESS	Backup completed with warnings or incomplete application integration

A PARTIAL_SUCCESS backup must be reviewed before considering it suitable for recovery.

12. Important Backup Limitations

The current framework primarily protects OpenShift configuration and Kubernetes resource definitions.

The following require separate implementation and validation:

IBM API Connect native backups.
Management, Portal and Analytics application data.
Gateway recovery.
Persistent application data.
ODF and object storage.
etcd and control-plane recovery.
Certificates and encryption keys.

Kubernetes YAML exports do not replace application-native backups or persistent storage protection.

Automatic retention deletion is currently disabled.

13. Disaster Recovery

Refer to:

text
/opt/openshift-backup/RESTORE.md


For operational issues, refer to:

text
/opt/openshift-backup/TROUBLESHOOTING.md


Always verify archive checksums and application recovery requirements before restoration.

14. Operational Checklist
Activity	Frequency
Manual backup validation	Before enabling automation
Automated backup execution	Daily at 1:00 AM
Backup archive verification	After backup execution
Remote storage monitoring	Regularly
Backup report inspection	After execution
Application backup validation	As per application recovery policy
Disaster recovery testing	Periodically

Final Principle: A successfully generated and transferred archive does not guarantee complete application recoverability. A reliable disaster recovery solution requires application-native backups, persistent data protection and tested restoration procedures.
