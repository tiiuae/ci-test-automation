# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Library             String
Resource            ssh.resource


*** Keywords ***
Save log
    [Arguments]       ${host}=${HOST}  ${since}=${EMPTY}
    Switch to vm  ${host}
    ${journalctl_cmd}    Set Variable    journalctl
    IF    '${since}' != '${EMPTY}'
        ${journalctl_cmd}    Set Variable    journalctl --since "@${since}"
    END
    Run Command   ${journalctl_cmd} > /tmp/jrnl.txt${\n}
    Run Command   cat /tmp/jrnl.txt${\n}

Get Increased Number Of Sealed Logs
    [Arguments]        ${vm}    ${seals_before}    ${sealer}=False    ${switch_vm}=True
    ${seals_after}     Get Number Of Sealed Logs    ${vm}    sealer=${sealer}    switch_vm=${switch_vm}
    Should Be True     ${seals_after} > ${seals_before}
    ...                Sealed log count in ${vm} has not increased: ${seals_before} -> ${seals_after}
    RETURN             ${seals_after}

Get Number Of Sealed Logs
    [Arguments]       ${vm}    ${sealer}=False    ${switch_vm}=True
    IF    ${switch_vm}
        Switch To Vm    ${vm}
    END
    IF    ${sealer}
        ${output}     Run Command    logseald verify-sealer --state-dir /var/lib/logseald/sealer    sudo=True
        Should Contain    ${output}    PASS    Log sealer failed in ${vm}
        ${matches}    Get Regexp Matches    ${output}    (\\d+) total seals    1
    ELSE
        ${state_dir}  Set Variable If    '${vm}'=='${HOST}'    /persist/common/logseald/producer    /var/lib/logseald/producer
        ${output}     Run Command    logseald verify-producer --state-dir ${state_dir} --cert /etc/givc/cert.pem --source ${vm}    sudo=True
        Should Contain    ${output}    PASS    Log sealing failed in ${vm}
        ${matches}    Get Regexp Matches    ${output}    (\\d+) sealed total    1
    END
    ${seal_count}    Convert To Integer    ${matches}[0]
    RETURN           ${seal_count}

Verify Log Sealing In Current VM
    [Arguments]        ${vm}    ${log}
    ${seals_before}    Get Number Of Sealed Logs    ${vm}    switch_vm=${False}
    Run Command        logger --priority=user.info "${log}"
    ${out}             Wait Until Keyword Succeeds    5x    1s
    ...                Run Command    journalctl --no-pager MESSAGE="${log}" | grep -F -- "${log}"
    Should Contain     ${out}    ${log}    Log was not created in ${vm}
    ${seals_after}     Wait Until Keyword Succeeds
    ...                10x    1s    Get Increased Number Of Sealed Logs
    ...                ${vm}    ${seals_before}    switch_vm=${False}
    Log    ${vm}: sealed logs ${seals_before} -> ${seals_after}    console=True
    RETURN    ${seals_after}

Verify Received Journal Entry Count
    [Documentation]    Check the exact number of matching messages in the receiver journal on the current VM.
    [Arguments]        ${log_dir}    ${message}    ${expected_count}=1
    ${entries}         Run Command
    ...                journalctl -D '${log_dir}' -t ghaf-replay-test 'MESSAGE=${message}' -o cat --quiet --no-pager
    ...                sudo=True
    ${lines}           Split To Lines    ${entries}
    ${count}           Count Values In List    ${lines}    ${message}
    Should Be Equal As Integers    ${count}    ${expected_count}
    ...                Received journal entry '${message}': expected ${expected_count}, found ${count}

Save Journal Forwarding Logs
    [Arguments]        ${sender_vm}    ${log_dir}
    FOR    ${vm}    IN    ${ADMIN_VM}    ${sender_vm}
        Switch to vm    ${vm}
        IF    $vm == $ADMIN_VM
            Run Command    journalctl -D '${log_dir}' -t ghaf-replay-test --no-pager -n 200    sudo=True
            Run Command    journalctl -u ghaf-journal-receiver.service --no-pager -n 200    sudo=True
        ELSE
            Run Command    journalctl -u systemd-journal-upload.service --no-pager -n 200    sudo=True
        END
    END
