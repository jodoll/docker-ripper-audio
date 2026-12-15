#!/bin/bash

echo "Using this daily? Please sponsor me at https://github.com/sponsors/rix1337 - any amount counts!"

# /config (may be mounted read-only) is only read from. The scripts are run
# from a fresh copy in /work, rebuilt at every container start.
WORK_DIR=/work
mkdir -p ${WORK_DIR}

# copy runtime files: user versions from /config win over image defaults in /ripper
for FILE in ripper.sh abcde.conf CDrip.sh; do
    if [[ -f /config/${FILE} ]]; then
        echo "Found ${FILE} in /config, using it."
        cp -f /config/${FILE} ${WORK_DIR}/${FILE}
    elif [[ -f /ripper/${FILE} ]]; then
        cp -f /ripper/${FILE} ${WORK_DIR}/${FILE}
    elif [[ "${FILE}" != "CDrip.sh" ]]; then
        echo "ERROR: missing /ripper/${FILE} - this is a bug in the image."
        exit 1
    fi
done

# Update abcde OUTPUTDIR if specified in env variables
if [ -z ${STORAGE_CD+x} ]; then
    echo "STORAGE_CD not set, defaulting to /out/Ripper/CD"
else
    echo "Custom STORAGE_CD is set, updating abcde.conf with OUTPUTDIR=${STORAGE_CD}"
    sed -i "/OUTPUTDIR=/c\\OUTPUTDIR=$STORAGE_CD" ${WORK_DIR}/abcde.conf
fi

# Apply global abcde.conf overrides from ABCDE_* environment variables.
# Values are appended to the config: abcde sources it as shell, so appended
# assignments win over the defaults above them. %q quoting keeps $, spaces
# and quotes literal (e.g. the ${...} placeholders in the output formats).
for KEY in ACTIONS OUTPUTFORMAT VAOUTPUTFORMAT ONETRACKOUTPUTFORMAT VAONETRACKOUTPUTFORMAT; do
    ENV_KEY="ABCDE_${KEY}"
    VALUE="${!ENV_KEY}"
    if [ -n "${VALUE}" ]; then
        printf '%s=%q\n' "${KEY}" "${VALUE}" >> ${WORK_DIR}/abcde.conf
        echo "Custom ${ENV_KEY} is set, appended ${KEY} to abcde.conf"
    fi
done

# Check if custom group is set and create it if it doesn't exist
if [ -z ${FILEGROUP+x} ]; then
    echo "Custom group not set, defaulting to users"
    FILEGROUP="users"
else
    echo "Custom group set"
    if [ $(getent group ${FILEGROUP}) ]; then
        echo "Group already exists, skipping."
    else
        if [ -z ${FILEGROUPID+x} ]; then
            FILEGROUPID="4321"
            echo "FILEGROUPID not set, defaulting to ID ${FILEGROUPID}"
        else
            echo "Using custom FILEGROUPID ${FILEGROUPID}"
        fi
        echo "Making custom group ${FILEGROUP} with ID ${FILEGROUPID}"
        groupadd -g ${FILEGROUPID} ${FILEGROUP}
    fi
fi

# Check if custom user is set and create it if it doesn't exist
if [ -z ${FILEUSER+x} ]; then
    echo "Custom user not set, defaulting to nobody"
    FILEUSER="nobody"
else
    echo "Custom user set"
    if id "${FILEUSER}" >/dev/null 2>&1; then
        echo "User already exists, skipping."
    else
        if [ -z ${FILEUSERID+x} ]; then
            FILEUSERID="321"
            echo "FILEUSERID not set, defaulting to ID ${FILEUSERID}"
        else
            echo "Using custom FILEUSERID ${FILEUSERID}"
        fi
        echo "Making custom group ${FILEUSER} with ID ${FILEUSERID}"
        useradd -g ${FILEGROUP} -u ${FILEUSERID} ${FILEUSER}
    fi
fi

# Check if custom permissions are set
if [ -z ${FILEMODE+x} ]; then
    echo "Custom file not permissions set, defaulting to g+rw"
    FILEMODE="g+rw"
else
    echo "Custom file permissions set to ${FILEMODE}"
fi

# permissions
chown -R ${FILEUSER}:${FILEGROUP} ${WORK_DIR}
chmod -R ${FILEMODE} ${WORK_DIR}

chmod +x ${WORK_DIR}/ripper.sh

bash ${WORK_DIR}/ripper.sh
