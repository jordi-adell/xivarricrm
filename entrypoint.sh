#!/bin/bash
set -euo pipefail

CONFIG_FILE=/apps/public/legacy/config.php
WAIT_INTERVAL="${WAIT_INTERVAL:-5}"

wait_for_database() {
    echo "Waiting for database at ${DB_HOST}..."
    until php -r "
        \$mysqli = @mysqli_connect('${DB_HOST}', '${DB_USER}', '${DB_PASSWORD}', '${DB_NAME}');
        exit(\$mysqli ? 0 : 1);
    "; do
        sleep 2
    done
    echo "Database is up."
}

start_temporary_apache() {
    echo "Starting temporary Apache instance for self-checks..."
    apache2ctl start
    until php -r "exit(@file_get_contents('http://localhost:8888/') === false ? 1 : 0);" >/dev/null 2>&1; do
        sleep 1
    done

    echo "Waiting for ${SITE_URL} to be reachable through the reverse proxy..."
    until php -r "exit(@file_get_contents('${SITE_URL}/') === false ? 1 : 0);" >/dev/null 2>&1; do
        sleep 1
    done
}

stop_temporary_apache() {
    apache2ctl stop
    sleep 1
}

installed_version() {
    php bin/console suitecrm:version 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true
}

series() {
    echo "$1" | cut -d. -f1,2
}

upgrade_action() {
    local image_version="$1" installed="$2" flag="$3"

    if [ -z "${installed}" ]; then
        echo "unknown"
    elif [ "${image_version}" = "${installed}" ]; then
        echo "skip"
    elif [ "$(series "${image_version}")" != "$(series "${installed}")" ]; then
        echo "manual-minor"
    elif [ "${flag}" = "yes" ]; then
        echo "upgrade"
    else
        echo "needs-flag"
    fi
}

upgrade_suitecrm() {
    local version="$1"
    local zip_url="https://github.com/SuiteCRM/SuiteCRM-Core/releases/download/v${version}/SuiteCRM-${version}.zip"
    local zip_path="/tmp/suitecrm-upgrade.zip"

    echo "Downloading SuiteCRM ${version} upgrade package..."
    curl -fsSL -o "${zip_path}" "${zip_url}"

    start_temporary_apache

    echo "Running SuiteCRM upgrade to ${version}..."
    php bin/console suitecrm:app:upgrade -p "${zip_path}"
    php bin/console suitecrm:app:upgrade-finalize -t "${version}"

    stop_temporary_apache
    rm -f "${zip_path}"
}

install_suitecrm() {
    start_temporary_apache

    echo "Running SuiteCRM installer..."
    php bin/console suitecrm:app:install \
        -u "${SUITECRM_ADMIN_USER}" \
        -p "${SUITECRM_ADMIN_PASSWORD}" \
        -U "${DB_USER}" \
        -P "${DB_PASSWORD}" \
        -H "${DB_HOST}" \
        -N "${DB_NAME}" \
        -S "${SITE_URL}" \
        -d "${DEMO_DATA}"

    stop_temporary_apache
}

handle_upgrade() {
    local image_version="$1" flag="$2"
    local installed action
    installed=$(installed_version)
    action=$(upgrade_action "${image_version}" "${installed}" "${flag}")

    case "${action}" in
        skip)
            echo "SuiteCRM ${installed} is current, skipping upgrade."
            ;;
        upgrade)
            echo "Upgrading SuiteCRM from ${installed} to ${image_version}..."
            upgrade_suitecrm "${image_version}"
            ;;
        needs-flag)
            echo "Image is ${image_version} but ${installed} is installed. Refusing to upgrade automatically; run 'make upgrade'."
            return 1
            ;;
        manual-minor)
            echo "Minor/major version change detected (${installed} -> ${image_version}). Refusing to start; upgrade manually."
            return 1
            ;;
        *)
            echo "Could not determine the installed SuiteCRM version; refusing to start."
            return 1
            ;;
    esac
}

wait_for_version() {
    local image_version="$1"
    echo "Waiting for SuiteCRM ${image_version} to be installed..."
    until [ "$(installed_version)" = "${image_version}" ]; do
        sleep "${WAIT_INTERVAL}"
    done
}

wait_for_config() {
    echo "Waiting for the app container to finish installing SuiteCRM..."
    until [ -f "${CONFIG_FILE}" ]; do
        sleep 2
    done
}

main() {
    : "${DB_HOST:?}" "${DB_NAME:?}" "${DB_USER:?}" "${DB_PASSWORD:?}"
    : "${SUITECRM_ADMIN_USER:?}" "${SUITECRM_ADMIN_PASSWORD:?}" "${SITE_URL:?}"
    DEMO_DATA="${DEMO_DATA:-no}"
    local image_version
    image_version=$(cat /suitecrm-version)

    wait_for_database

    if [ "${1:-}" = "apache2-foreground" ]; then
        if [ ! -f "${CONFIG_FILE}" ]; then
            install_suitecrm
        else
            handle_upgrade "${image_version}" "${SUITECRM_UPGRADE:-no}"
        fi
    else
        wait_for_config
        wait_for_version "${image_version}"
    fi

    chown -R www-data:www-data /apps

    exec "$@"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
