OpenShift Backup Framework – Troubleshooting Guide
1. Purpose

This document provides troubleshooting procedures for the OpenShift Backup Framework running on Server 1 (helper) and transferring backup archives to Server 2 (Desk-20).

2. OpenShift Authentication Failure

Error:

text
You must be logged in to the server


Check authentication:

bash
oc whoami


Verify kubeconfig:

bash
echo "$KUBECONFIG"

ls -l /root/ocp01/ocp4-helpernode/ocp/auth/kubeconfig


Test cluster connectivity:

bash
oc get nodes


Ensure the configured kubeconfig is accessible to the backup execution account.

3. SSH Authentication Failure

Error:

text
Permission denied (publickey)


Check the private key:

bash
ls -l /root/.ssh/backup_ed25519


Test SSH:

bash
ssh -i /root/.ssh/backup_ed25519 \
bandaru@192.168.1.204


Verify that the corresponding public key exists in:

text
/home/bandaru/.ssh/authorized_keys


on Desk-20.

4. SSH Service Unavailable

Check SSH service on Desk-20.

For Ubuntu:

bash
sudo systemctl status ssh


Start if necessary:

bash
sudo systemctl enable --now ssh


Check listening port:

bash
sudo ss -tlnp | grep ':22'

5. SSH Host-Key Verification Failure

Error:

text
Host key verification failed


Check the trusted host entry on helper:

bash
ssh-keygen -F 192.168.1.204 \
-f /root/.ssh/known_hosts


Verify the server fingerprint through a trusted channel.

Do not disable:

bash
StrictHostKeyChecking=yes

6. Remote Destination Directory Failure

Check on Desk-20:

bash
ls -ld /home/bandaru/backup

ls -ld /home/bandaru/backup/OpenShift


Verify available storage:

bash
df -h /home/bandaru/backup


Ensure the bandaru account has write permissions.

7. SSH Connectivity Test

From helper:

bash
ssh -i /root/.ssh/backup_ed25519 \
bandaru@192.168.1.204 \
'hostname && test -w /home/bandaru/backup/OpenShift && echo SUCCESS'


Expected:

text
Desk-20
SUCCESS

8. Missing OpenShift Resources

Check available API resources:

bash
oc api-resources


Check CRDs:

bash
oc get crd


Some resources may not exist in every OpenShift installation.

Review the backup log for warnings about unavailable optional resources.

9. Archive Creation or Streaming Failure

Check required utilities:

bash
command -v oc
command -v ssh
command -v python3
command -v tar
command -v sha256sum


Check available storage:

bash
df -h


Check SSH connectivity and remote directory permissions.

Inspect the remote staging directory:

bash
ls -lah /home/bandaru/backup/OpenShift/.staging/


Do not treat an incomplete staging directory as a completed backup.

10. SHA256 Verification Failure

Error:

text
FAILED


Possible causes:

Incomplete archive.
Corrupted archive.
Storage problems.
Unexpected file modification.

Verify the archive again:

bash
sha256sum -c <BACKUP_ID>.tar.gz.sha256


Do not use an archive that fails checksum verification.

11. Backup Already Running

The framework uses flock to prevent overlapping executions.

Check:

bash
ps -ef | grep '[o]penshift-backup'


Check the lock:

bash
ls -l /var/lock/openshift-backup.lock


Do not remove the lock while a backup is actively running.

12. Cron Automation Failure

Check root Cron:

bash
sudo crontab -l


Expected entry:

cron
0 1 * * * /usr/local/bin/openshift-backup.sh all automated


Check Cron service:

bash
sudo systemctl status crond


On Ubuntu, the service is generally named:

bash
sudo systemctl status cron


Review system logs:

bash
sudo journalctl -u crond

sudo journalctl -u cron


Verify:

Script permissions.
Configuration availability.
Kubeconfig permissions.
SSH private key permissions.
Remote destination availability.
Cron execution environment.
13. PARTIAL_SUCCESS Status

A PARTIAL_SUCCESS backup means execution completed with warnings or incomplete application integration.

Inspect the local execution log:

bash
ls -lah /var/log/openshift-backup/all/


Inspect the remote report:

bash
cat /home/bandaru/backup/OpenShift/<BACKUP_ID>/backup-report.txt


Inspect metadata:

bash
cat /home/bandaru/backup/OpenShift/<BACKUP_ID>/metadata.json


Review:

Missing optional resources.
Namespace collection warnings.
API Connect backup integration.
Persistent storage protection.
Application backup status.

The current framework reports that IBM API Connect native backup integration is not configured.

14. Remote Storage Full

On Desk-20:

bash
df -h /home/bandaru/backup


Check backup storage consumption:

bash
du -sh /home/bandaru/backup/OpenShift


Do not delete existing recovery points without reviewing retention requirements.

15. Log Locations
Server 1 – helper
text
/var/log/openshift-backup/


List logs:

bash
ls -lah /var/log/openshift-backup/all/

Server 2 – Desk-20
text
/home/bandaru/backup/OpenShift/<BACKUP_ID>/


Files:

text
<BACKUP_ID>.tar.gz
<BACKUP_ID>.tar.gz.sha256
metadata.json
backup-report.txt

16. Common Diagnostic Commands
bash
oc whoami

oc get nodes

oc get namespaces

oc get pods -A

oc get pvc -A

oc get pv

oc get crd

df -h

free -h

ssh bandaru@192.168.1.204

sudo crontab -l

sudo systemctl status crond

17. Escalation Procedure

If a backup fails:

Record the Backup ID.
Preserve the execution log.
Identify the affected component.
Record the exact error message.
Check OpenShift and SSH connectivity.
Check remote storage availability.
Inspect remote staging files.
Verify archive integrity.
Escalate to the appropriate administrator.

Do not report a backup as successful without verifying its archive, checksum and recovery requirements.

18. Related Documentation
README.md – Installation, configuration and backup execution.
RESTORE.md – Backup validation and disaster recovery.

Important: Never consider a PARTIAL_SUCCESS backup a fully validated disaster recovery solution without investigating its warnings and confirming application data protection.
