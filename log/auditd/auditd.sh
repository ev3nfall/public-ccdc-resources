#!/bin/bash
set -o pipefail
GITHUB_URL="https://raw.githubusercontent.com/BYU-CCDC/public-ccdc-resources/main"
GETOPT_SPEC="g:l:"

function source_libsh {
    # If run from a cloned GitHub repo, source lib.sh from the repo.
    local script_path="$(realpath "$0")"
    if [[ "$script_path" == *public-ccdc-resources* && -f "$(dirname "$script_path")/../../linux/lib.sh" ]]; then
        source "$(dirname "$script_path")/../../linux/lib.sh"
    elif [[ "$LOCAL" == true && -f "$GITHUB_URL/linux/lib.sh" ]]; then
        source "$GITHUB_URL/linux/lib.sh"
    elif [ -f "lib.sh" ]; then
        source ./lib.sh
    else
        echo "Attempting to fetch lib.sh from GitHub..."
        libsh=$(curl -fsSL "$GITHUB_URL/linux/lib.sh")
        if [ $? -ne 0 ]; then
            libsh=$(wget -qO - "$GITHUB_URL/linux/lib.sh")
            if [ $? -ne 0 ]; then
                echo "ERROR: Failed to fetch lib.sh"
                exit 1
            fi
        fi
        source <(echo "$libsh")
        echo "$libsh" > lib.sh
    fi

    if ! declare -F get_os_info >/dev/null; then
        echo "ERROR: lib.sh source failed"
        exit 1
    fi
}

function download_or_local {
    local resource=$1
    local output=$2

    if [[ -z "$resource" || -z "$output" ]]; then
        log_error "Resource and output are required"
        return 1
    fi

    if [[ "$LOCAL" == true && "$resource" == "$GITHUB_URL"* ]]; then
        if [[ ! -f "$resource" ]]; then
            log_error "Local file not found: $resource"
            return 1
        fi
        cp "$resource" "$output" || return 1
        log_debug "Copied from local Github to $output"
        return 0
    fi

    if ! download "$resource" "$output"; then
        log_error "Failed to download $resource"
        return 1
    fi
}

function install_integrity_plugin {
    # Each of these paths already has a watch in ccdc.rules.
    local baseline_paths=(
        /etc/ssh/sshd_config
        /etc/passwd
        /etc/services
        /etc/sudoers
    )
    local plugin_tmp watched
    local plugin=/usr/local/sbin/integrity-plugin.sh
    local config=/etc/audit/plugins.d/integrity.conf
    local log=/var/log/integrity-alerts.jsonl

    if [[ ! -x /usr/bin/python3 ]]; then
        install_package python3 || return 1
    fi

    plugin_tmp=$(mktemp) || return 1
    if ! download_or_local "$GITHUB_URL/log/auditd/integrity-plugin.sh" "$plugin_tmp" ||
       [[ $(head -n 1 "$plugin_tmp") != '#!/bin/bash' ]] ||
       ! bash -n "$plugin_tmp" ||
       ! install -o root -g root -m 0750 "$plugin_tmp" "$plugin"; then
        rm -f -- "$plugin_tmp"
        log_error "Failed to install the integrity plugin"
        return 1
    fi
    rm -f -- "$plugin_tmp"

    # Preserve existing baselines when the installer runs again.
    install -d -o root -g root -m 0700 /root/clean || return 1
    for watched in "${baseline_paths[@]}"; do
        if [[ ! -f "$watched" ]]; then
            log_info "Skipping integrity baseline for missing file: $watched"
            continue
        fi
        if [[ ! -f "/root/clean$watched" ]]; then
            (cd / && cp -p --parents -- "${watched#/}" /root/clean/) || return 1
