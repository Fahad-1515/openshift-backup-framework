#!/bin/bash

# ==========================================================
# OPENSHIFT BACKUP FRAMEWORK
#
# SOURCE      : helper
# DESTINATION : Desk-20
# METHOD      : DIRECT SSH STREAMING
#
# LOCAL ARCHIVE  : DISABLED
# LOCAL PAYLOAD  : DISABLED
# REMOTE ARCHIVE : ENABLED
#
# ==========================================================

set -Eeuo pipefail

# ==========================================================
# OpenShift CLI configuration
# ==========================================================

export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

OC_BIN="/usr/local/bin/oc"

if [[ ! -x "$OC_BIN" ]]; then
    echo "ERROR: oc CLI unavailable"
    exit 1
fi

oc() {
    "$OC_BIN" "$@"
}

umask 077

CONFIG="/etc/openshift-backup/openshift-backup.conf"

if [[ ! -f "$CONFIG" ]]; then
    echo "ERROR: Configuration not found"
    exit 1
fi

set -a
source "$CONFIG"
set +a

export KUBECONFIG

# ==========================================================
# ARGUMENTS
# ==========================================================

COMPONENT="${1:-all}"
MODE="${2:-manual}"

case "$COMPONENT" in
    all|management|portal|analytics|gateway|shared)
        ;;
    *)
        echo "Invalid component"
        exit 1
        ;;
esac

case "$MODE" in
    manual|automated)
        ;;
    *)
        echo "Invalid execution mode"
        exit 1
        ;;
esac

# ==========================================================
# REQUIRED SETTINGS
# ==========================================================

for VALUE in \
    KUBECONFIG \
    REMOTE_HOST \
    REMOTE_USER \
    REMOTE_BASE \
    SSH_KEY \
    LOCAL_LOG_DIR \
    LOCK_FILE
do
    if [[ -z "${!VALUE:-}" ]]; then
        echo "ERROR: Missing configuration: $VALUE"
        exit 1
    fi
done

if [[ "${DIRECT_REMOTE_STORAGE:-false}" != "true" ]]; then
    echo "ERROR: DIRECT_REMOTE_STORAGE must be true"
    exit 1
fi

if [[ "${STREAMING_ENABLED:-false}" != "true" ]]; then
    echo "ERROR: STREAMING_ENABLED must be true"
    exit 1
fi

if [[ "${BACKUP_SECRETS:-false}" != "false" ]]; then
    echo "ERROR: Generic Secret export is disabled"
    exit 1
fi

[[ -r "$KUBECONFIG" ]] || {
    echo "ERROR: Kubeconfig unavailable"
    exit 1
}

[[ -r "$SSH_KEY" ]] || {
    echo "ERROR: SSH private key unavailable"
    exit 1
}

# ==========================================================
# REQUIRED COMMANDS
# ==========================================================

for CMD in oc ssh python3 flock tee date hostname; do
    command -v "$CMD" >/dev/null 2>&1 || {
        echo "ERROR: Missing command: $CMD"
        exit 1
    }
done

# ==========================================================
# DIRECTORIES AND LOCK
# ==========================================================

mkdir -p "$LOCAL_LOG_DIR"
mkdir -p "$(dirname "$LOCK_FILE")"

exec 9>"$LOCK_FILE"

if ! flock -n 9; then
    echo "ERROR: Backup already running"
    exit 1
fi

# ==========================================================
# BACKUP IDENTIFICATION
# ==========================================================

BACKUP_ID=$(date +%Y%m%d_%H%M%S)

START_TIME=$(date --iso-8601=seconds)

SOURCE_HOST=$(hostname)

LOG_DIR="$LOCAL_LOG_DIR/$COMPONENT"

mkdir -p "$LOG_DIR"

LOG_FILE="$LOG_DIR/backup_${BACKUP_ID}.log"

exec > >(tee -a "$LOG_FILE") 2>&1

ARCHIVE="${BACKUP_ID}.tar.gz"

REMOTE="${REMOTE_USER}@${REMOTE_HOST}"

STAGING="${REMOTE_BASE}/.staging/${BACKUP_ID}"

FINAL="${REMOTE_BASE}/${BACKUP_ID}"

SSH_OPTIONS=(
    -i "$SSH_KEY"
    -o BatchMode=yes
    -o ConnectTimeout="${SSH_CONNECT_TIMEOUT:-15}"
    -o StrictHostKeyChecking=yes
)

# ==========================================================
# LOGGING
# ==========================================================

log() {
    echo "[$(date '+%F %T')] $*"
}

fatal() {
    log "FATAL: $*"
    exit 1
}

# ==========================================================
# START
# ==========================================================

log "============================================"
log "OPENSHIFT DIRECT STREAMING BACKUP"
log "============================================"

log "Backup ID: $BACKUP_ID"
log "Source: $SOURCE_HOST"
log "Destination: $REMOTE"
log "Component: $COMPONENT"
log "Mode: $MODE"

log "Local archive: DISABLED"
log "Local payload: DISABLED"

# ==========================================================
# OPENSHIFT VALIDATION
# ==========================================================

oc whoami >/dev/null 2>&1 ||
    fatal "OpenShift authentication failed"

OC_USER=$(oc whoami)

CLUSTER_ID=$(oc get infrastructure cluster \
    -o jsonpath='{.status.infrastructureName}' \
    2>/dev/null || echo "Unknown")

OC_VERSION=$(oc version -o json 2>/dev/null || echo "{}")

log "OpenShift user: $OC_USER"
log "Cluster: $CLUSTER_ID"

# ==========================================================
# REMOTE VALIDATION
# ==========================================================

log "Checking Server 2 connectivity"

ssh "${SSH_OPTIONS[@]}" "$REMOTE" \
    "test -d '$REMOTE_BASE' && test -w '$REMOTE_BASE'" ||
    fatal "Remote directory unavailable"

# ==========================================================
# REMOTE STAGING
# ==========================================================

ssh "${SSH_OPTIONS[@]}" "$REMOTE" "
    mkdir -p '$REMOTE_BASE/.staging'
    test ! -e '$STAGING'
    test ! -e '$FINAL'
    mkdir '$STAGING'
" || fatal "Remote staging creation failed"

# ==========================================================
# EXPORT ENVIRONMENT
# ==========================================================

export BACKUP_ID START_TIME SOURCE_HOST
export COMPONENT MODE OC_USER CLUSTER_ID OC_VERSION

export REMOTE REMOTE_BASE STAGING FINAL ARCHIVE
export SSH_KEY
export SSH_CONNECT_TIMEOUT="${SSH_CONNECT_TIMEOUT:-15}"

export MANAGEMENT_NAMESPACE PORTAL_NAMESPACE
export ANALYTICS_NAMESPACE GATEWAY_NAMESPACE

export BACKUP_CLUSTER_RESOURCES
export BACKUP_NAMESPACED_RESOURCES
export BACKUP_APIC_RESOURCES

export APPLICATION_BACKUP_HOOK="${APPLICATION_BACKUP_HOOK:-}"

# ==========================================================
# PYTHON STREAMING ENGINE
# ==========================================================

python3 - <<'PYTHON'

import os
import sys
import json
import tarfile
import hashlib
import subprocess
import shlex
import io
import datetime
import time

E = os.environ

backup_id = E["BACKUP_ID"]
component = E["COMPONENT"]
archive = E["ARCHIVE"]

remote = E["REMOTE"]
staging = E["STAGING"]
final = E["FINAL"]

ssh_key = E["SSH_KEY"]
timeout = E["SSH_CONNECT_TIMEOUT"]

resource_count = 0
warnings = []
errors = []

start_time = E["START_TIME"]

application_status = "REQUIRES_CONFIGURATION"

ssh_options = [
    "ssh",
    "-i", ssh_key,
    "-o", "BatchMode=yes",
    "-o", "ConnectTimeout=" + timeout,
    "-o", "StrictHostKeyChecking=yes"
]


def log(message):
    print(
        "[" + datetime.datetime.now().strftime("%F %T") + "] "
        + message,
        flush=True
    )


def warn(message):
    warnings.append(message)
    log("WARNING: " + message)


def remote_command(command):

    return subprocess.run(
        ssh_options + [remote, command],
        capture_output=True,
        text=True
    )


def oc_output(args, optional=True):

    result = subprocess.run(
        ["oc"] + args,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE
    )

    if result.returncode != 0:

        message = result.stderr.decode(
            errors="replace"
        ).strip()

        if optional:
            warn("Unavailable resource: " + " ".join(args))
            return None

        raise RuntimeError(
            "OpenShift command failed: "
            + message
        )

    return result.stdout


def add_file(tar, name, content):

    if isinstance(content, str):
        content = content.encode()

    info = tarfile.TarInfo(name)

    info.size = len(content)
    info.mode = 0o600
    info.mtime = int(time.time())

    tar.addfile(
        info,
        io.BytesIO(content)
    )


def remote_write(filename, content):

    result = subprocess.run(
        ssh_options + [
            remote,
            "cat > " + shlex.quote(staging + "/" + filename)
        ],
        input=content,
        text=True
    )

    if result.returncode != 0:
        raise RuntimeError(
            "Remote metadata write failed: " + filename
        )


def main():

    global resource_count
    global application_status

    remote_archive = staging + "/" + archive

    log("Opening remote archive stream")

    stream = subprocess.Popen(
        ssh_options + [
            remote,
            "umask 077 && cat > "
            + shlex.quote(remote_archive)
        ],
        stdin=subprocess.PIPE
    )

    try:

        with tarfile.open(
            fileobj=stream.stdin,
            mode="w|gz"
        ) as tar:

            # ==============================================
            # CLUSTER INFORMATION
            # ==============================================

            if E["BACKUP_CLUSTER_RESOURCES"] == "true":

                commands = {

                    "version.yaml": [
                        "version", "-o", "yaml"
                    ],

                    "nodes.yaml": [
                        "get", "nodes", "-o", "yaml"
                    ],

                    "namespaces.yaml": [
                        "get", "namespaces", "-o", "yaml"
                    ],

                    "clusteroperators.yaml": [
                        "get", "clusteroperators", "-o", "yaml"
                    ],

                    "clusterversion.yaml": [
                        "get", "clusterversion", "-o", "yaml"
                    ],

                    "api-resources.txt": [
                        "api-resources"
                    ]
                }

                for filename, args in commands.items():

                    output = oc_output(args)

                    if output is not None:

                        add_file(
                            tar,
                            "payload/cluster-information/" + filename,
                            output
                        )

                        resource_count += 1

            # ==============================================
            # CLUSTER RESOURCES
            # ==============================================

            cluster_resources = [

                "crd",
                "clusterroles",
                "clusterrolebindings",
                "storageclasses",
                "persistentvolumes",
                "clusteroperators",
                "cs",
                "csv",
                "subscriptions",
                "catalogsources",
                "machineconfigs",
                "machineconfigpools",
                "networks",
                "dnses",
                "ingresses",
                "images",
                "proxies",
                "infrastructure"
            ]

            if E["BACKUP_CLUSTER_RESOURCES"] == "true":

                for resource in cluster_resources:

                    output = oc_output([
                        "get",
                        resource,
                        "-o",
                        "yaml"
                    ])

                    if output is not None:

                        add_file(
                            tar,
                            "payload/cluster-resources/"
                            + resource + ".yaml",
                            output
                        )

                        resource_count += 1

            # ==============================================
            # NAMESPACE DISCOVERY
            # ==============================================

            namespace_map = {

                "management": E["MANAGEMENT_NAMESPACE"],

                "portal": E["PORTAL_NAMESPACE"],

                "analytics": E["ANALYTICS_NAMESPACE"],

                "gateway": E["GATEWAY_NAMESPACE"]
            }

            if component in ("all", "shared"):

                output = oc_output([
                    "get",
                    "namespaces",
                    "-o",
                    "jsonpath={range .items[*]}{.metadata.name}{'\\n'}{end}"
                ], optional=False)

                namespaces = [
                    x.strip()
                    for x in output.decode().splitlines()
                    if x.strip()
                ]

            elif component in namespace_map:

                namespaces = [namespace_map[component]]

            else:

                namespaces = []

            for namespace in namespaces:

                if not namespace or namespace == "REPLACE_ME":
                    raise RuntimeError(
                        "Invalid namespace configuration"
                    )

            # ==============================================
            # NAMESPACED RESOURCES
            # ==============================================

            resources = [

                "deployments",
                "statefulsets",
                "daemonsets",
                "replicasets",
                "services",
                "routes",
                "configmaps",
                "serviceaccounts",
                "roles",
                "rolebindings",
                "networkpolicies",
                "resourcequotas",
                "limitranges",
                "persistentvolumeclaims",
                "cronjobs",
                "jobs",
                "horizontalpodautoscalers",
                "poddisruptionbudgets",
                "ingresses"
            ]

            if E["BACKUP_NAMESPACED_RESOURCES"] == "true":

                for namespace in namespaces:

                    log("Processing namespace: " + namespace)

                    output = oc_output([
                        "get",
                        "namespace",
                        namespace,
                        "-o",
                        "yaml"
                    ], optional=False)

                    add_file(
                        tar,
                        "payload/namespaces/"
                        + namespace + "/namespace.yaml",
                        output
                    )

                    for resource in resources:

                        output = oc_output([
                            "get",
                            resource,
                            "-n",
                            namespace,
                            "-o",
                            "yaml"
                        ])

                        if output is not None:

                            add_file(
                                tar,
                                "payload/namespaces/"
                                + namespace
                                + "/resources/"
                                + resource
                                + ".yaml",
                                output
                            )

                            resource_count += 1

            # ==============================================
            # API CONNECT INVENTORY
            # ==============================================

            if E["BACKUP_APIC_RESOURCES"] == "true":

                commands = {

                    "crds.txt": ["get", "crd"],

                    "pods.txt": ["get", "pods", "-A"],

                    "api-resources.txt": ["api-resources"]
                }

                for filename, args in commands.items():

                    output = oc_output(args)

                    if output is not None:

                        add_file(
                            tar,
                            "payload/api-connect/" + filename,
                            output
                        )

            # ==============================================
            # APPLICATION BACKUP STATUS
            # ==============================================

            if component == "shared":

                application_status = "NOT_IN_SCOPE"

            else:

                application_status = "REQUIRES_CONFIGURATION"

                warn(
                    "IBM API Connect native backup "
                    "integration is not configured"
                )

            add_file(
                tar,
                "payload/application-backup-status.txt",

                "Application status: "
                + application_status
                + "\n"
                + "Kubernetes YAML exports do not replace "
                + "application-native backups.\n"
            )

            # ==============================================
            # COLLECTION SUMMARY
            # ==============================================

            add_file(
                tar,
                "payload/collection-summary.txt",

                json.dumps({

                    "backup_id": backup_id,

                    "source": E["SOURCE_HOST"],

                    "cluster": E["CLUSTER_ID"],

                    "component": component,

                    "resource_count": resource_count,

                    "application_status": application_status

                }, indent=4)
            )

        stream.stdin.close()

        if stream.wait() != 0:
            raise RuntimeError("SSH archive streaming failed")

    except Exception:

        try:
            stream.stdin.close()
            stream.wait()
        except Exception:
            pass

        raise

    # ==============================================
    # REMOTE VALIDATION
    # ==============================================

    log("Validating remote archive")

    validation = remote_command(
        "cd " + shlex.quote(staging)
        + " && tar -tzf " + shlex.quote(archive)
        + " >/dev/null"
        + " && sha256sum " + shlex.quote(archive)
        + " && stat -c%s " + shlex.quote(archive)
    )

    if validation.returncode != 0:

        raise RuntimeError(
            "Remote archive validation failed"
        )

    lines = validation.stdout.strip().splitlines()

    if len(lines) != 2:
        raise RuntimeError("Unexpected validation response")

    checksum = lines[0].split()[0]

    if len(checksum) != 64:
        raise RuntimeError("Invalid SHA256 response")

    archive_size = int(lines[1])

    if archive_size <= 0:
        raise RuntimeError("Empty remote archive")

    checksum_file = archive + ".sha256"

    checksum_content = checksum + "  " + archive + "\n"

    remote_write(
        checksum_file,
        checksum_content
    )

    # ==============================================
    # FINAL STATUS
    # ==============================================

    end_time = datetime.datetime.now().astimezone().isoformat()

    backup_status = (
        "PARTIAL_SUCCESS"
        if warnings or application_status == "REQUIRES_CONFIGURATION"
        else "SUCCESS"
    )

    metadata = {

        "project": "OpenShift Backup and Restore Framework",

        "backup_id": backup_id,

        "source": {

            "hostname": E["SOURCE_HOST"],

            "cluster": E["CLUSTER_ID"],

            "openshift_user": E["OC_USER"],

            "openshift_version": E["OC_VERSION"]
        },

        "destination": {

            "hostname": E["REMOTE_HOST"],

            "directory": final
        },

        "execution": {

            "component": component,

            "mode": E["MODE"],

            "start_time": start_time,

            "end_time": end_time,

            "status": backup_status
        },

        "components": {

            "application_status": application_status
        },

        "archive": {

            "filename": archive,

            "size_bytes": archive_size,

            "format": "tar.gz",

            "sha256": checksum,

            "validation": "SUCCESS"
        },

        "transfer": {

            "method": "DIRECT_SSH_STREAMING",

            "status": "SUCCESS",

            "remote_checksum": "SUCCESS"
        },

        "validation": {

            "archive_validation": True,

            "checksum_validation": True,

            "application_validation": False,

            "restore_tested": False
        },

        "resource_count": resource_count,

        "warnings": warnings,

        "errors": errors
    }

    report = f"""
==================================================
OPENSHIFT BACKUP EXECUTION REPORT
==================================================

Backup ID          : {backup_id}

Source             : {E['SOURCE_HOST']}

Destination        : {E['REMOTE_HOST']}

Component          : {component}

Mode               : {E['MODE']}

Start Time         : {start_time}

End Time           : {end_time}

--------------------------------------------------
COLLECTION
--------------------------------------------------

Resources Collected: {resource_count}

Warnings           : {len(warnings)}

--------------------------------------------------
APPLICATION
--------------------------------------------------

Application Status: {application_status}

--------------------------------------------------
ARCHIVE
--------------------------------------------------

Archive            : {archive}

Archive Size       : {archive_size}

SHA256             : {checksum}

Archive Validation : SUCCESS

--------------------------------------------------
TRANSFER
--------------------------------------------------

Method             : DIRECT SSH STREAM

Transfer Status    : SUCCESS

Remote Checksum    : SUCCESS

--------------------------------------------------
FINAL RESULT
--------------------------------------------------

Backup Status      : {backup_status}

Restore Tested     : FALSE

==================================================
"""

    # ==============================================
    # REMOTE METADATA
    # ==============================================

    remote_write(
        "metadata.json",
        json.dumps(metadata, indent=4) + "\n"
    )

    remote_write(
        "backup-report.txt",
        report
    )

    # ==============================================
    # CHECKSUM VERIFICATION
    # ==============================================

    verification = remote_command(
        "cd " + shlex.quote(staging)
        + " && sha256sum -c "
        + shlex.quote(checksum_file)
    )

    if verification.returncode != 0:

        raise RuntimeError("SHA256 verification failed")

    # ==============================================
    # REMOTE PUBLICATION
    # ==============================================

    publication = remote_command(

        "test ! -e " + shlex.quote(final)

        + " && mv "
        + shlex.quote(staging)
        + " "
        + shlex.quote(final)
    )

    if publication.returncode != 0:

        raise RuntimeError("Remote publication failed")

    log("============================================")

    log("BACKUP COMPLETED")

    log("Backup ID: " + backup_id)

    log("Remote: " + final)

    log("Archive: " + archive)

    log("Size: " + str(archive_size))

    log("SHA256: " + checksum)

    log("Resources: " + str(resource_count))

    log("Warnings: " + str(len(warnings)))

    log("Status: " + backup_status)

    log("Local archive: DISABLED")

    log("Local payload: DISABLED")

    return 0 if backup_status == "SUCCESS" else 2


try:

    sys.exit(main())

except Exception as exc:

    log("FATAL: " + str(exc))

    log(
        "Investigate remote staging directory: "
        + staging
    )

    sys.exit(1)

PYTHON

RESULT=$?

if [[ "$RESULT" -eq 0 ]]; then
    log "Backup finished successfully"
elif [[ "$RESULT" -eq 2 ]]; then
    log "Backup finished with PARTIAL_SUCCESS"
else
    log "Backup failed"
    exit 1
fi

exit "$RESULT"

