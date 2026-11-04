#!/usr/bin/env bats

setup() {
    source "${BATS_TEST_DIRNAME}/../entrypoint.sh"
}

@test "upgrade_action skips when versions are equal" {
    run upgrade_action 8.10.2 8.10.2 no
    [ "$status" -eq 0 ]
    [ "$output" = "skip" ]
}

@test "upgrade_action skips when versions are equal even with the flag" {
    run upgrade_action 8.10.2 8.10.2 yes
    [ "$output" = "skip" ]
}

@test "upgrade_action requires the flag for a patch bump" {
    run upgrade_action 8.10.2 8.10.1 no
    [ "$output" = "needs-flag" ]
}

@test "upgrade_action upgrades a patch bump when flag is yes" {
    run upgrade_action 8.10.2 8.10.1 yes
    [ "$output" = "upgrade" ]
}

@test "upgrade_action refuses a minor bump even with the flag" {
    run upgrade_action 8.11.0 8.10.2 yes
    [ "$output" = "manual-minor" ]
}

@test "upgrade_action refuses a major bump" {
    run upgrade_action 9.0.0 8.10.2 yes
    [ "$output" = "manual-minor" ]
}

@test "upgrade_action reports unknown when installed version is empty" {
    run upgrade_action 8.10.2 "" yes
    [ "$output" = "unknown" ]
}

@test "handle_upgrade does nothing when versions match" {
    installed_version() { echo 8.10.2; }
    upgrade_suitecrm() { echo UPGRADED; }
    run handle_upgrade 8.10.2 no
    [ "$status" -eq 0 ]
    [[ "$output" != *UPGRADED* ]]
}

@test "handle_upgrade fails and does not upgrade without the flag" {
    installed_version() { echo 8.10.1; }
    upgrade_suitecrm() { echo UPGRADED; }
    run handle_upgrade 8.10.2 no
    [ "$status" -eq 1 ]
    [[ "$output" != *UPGRADED* ]]
    [[ "$output" == *"make upgrade"* ]]
}

@test "handle_upgrade upgrades to the image version when flag is yes" {
    installed_version() { echo 8.10.1; }
    upgrade_suitecrm() { echo "UPGRADED $1"; }
    run handle_upgrade 8.10.2 yes
    [ "$status" -eq 0 ]
    [[ "$output" == *"UPGRADED 8.10.2"* ]]
}

@test "handle_upgrade fails on a minor bump and does not upgrade" {
    installed_version() { echo 8.10.2; }
    upgrade_suitecrm() { echo UPGRADED; }
    run handle_upgrade 8.11.0 yes
    [ "$status" -eq 1 ]
    [[ "$output" != *UPGRADED* ]]
}

@test "handle_upgrade fails when the installed version cannot be determined" {
    installed_version() { echo ""; }
    upgrade_suitecrm() { echo UPGRADED; }
    run handle_upgrade 8.10.2 yes
    [ "$status" -eq 1 ]
    [[ "$output" != *UPGRADED* ]]
}

@test "wait_for_version returns once installed version matches the image" {
    counter="${BATS_TEST_TMPDIR}/calls"
    echo 0 > "$counter"
    installed_version() {
        local n=$(( $(cat "$counter") + 1 ))
        echo "$n" > "$counter"
        [ "$n" -ge 3 ] && echo 8.10.2 || echo 8.10.1
    }
    WAIT_INTERVAL=0
    run wait_for_version 8.10.2
    [ "$status" -eq 0 ]
    [ "$(cat "$counter")" -ge 3 ]
}
