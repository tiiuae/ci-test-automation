# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0


*** Settings ***
Documentation       SSH command and interactive shell keywords.

Library             Collections
Library             SSHLibrary


*** Keywords ***
Run Command
    [Documentation]   By default, executes a command, checks that return code is 0 and returns output.
    ...    The return code can be validated in three modes using `rc_match`:
    ...    - `equal`      : return code must equal `compare_rc` (default)
    ...    - `not_equal`  : return code must NOT equal `compare_rc`
    ...    - `skip`       : do not validate the return code
    ...    The `return` argument controls which values are returned.
    ...    Possible values are: `out` (stdout), `err` (stderr) and `rc` (return code)
    ...    If only `out` is requested, stdout is returned directly. If `err` or `rc` is requested,
    ...    a list is returned in the order: out, err, rc (only including requested values).
    [Arguments]  ${cmd}  ${return}=out  ${sudo}=False  ${rc_match}=equal  ${compare_rc}=0  ${timeout}=60

    ${output}  ${err}  ${rc}    Execute Command  ${cmd}  return_stderr=True  return_rc=True  sudo=${sudo}  sudo_password=${PASSWORD}  timeout=${timeout}
    Log   Output: ${output} \nRc: ${rc} \nErr: ${err}

    # Error is not relevant if the return code is 0
    IF   ${rc} == 0
        ${err}   Set Variable   ${EMPTY}
    END

    IF    '${rc_match}' == 'equal'
        Should Be Equal As Integers        ${rc}  ${compare_rc}   Error with command: ${cmd} \nReturn code: ${rc}, expected: ${compare_rc} \nError: ${err} \n
    ELSE IF    '${rc_match}' == 'not_equal'
        Should Not Be Equal As Integers    ${rc}  ${compare_rc}   Error with command: ${cmd} \nReturn code: ${rc}, expected not to be equal with: ${compare_rc} \nError: ${err} \n
    ELSE IF    '${rc_match}' != 'skip'
        Fatal Error   Wrong rc_match type: ${rc_match}
    END

    IF  'err' in '${return}' or 'rc' in '${return}'
        ${results}    Create List
        IF  'out' in '${return}'  Append To List  ${results}  ${output}
        IF  'err' in '${return}'  Append To List  ${results}  ${err}
        IF  'rc' in '${return}'   Append To List  ${results}  ${rc}
        RETURN    @{results}
    ELSE IF   'out' in '${return}'
        RETURN   ${output}
    ELSE
        RETURN
    END

Run Command With Confidential Input
    [Documentation]    Read a secret into a shell variable, run a command, then unset the variable.
    [Arguments]        ${secret}    ${command}    ${ready_prompt}=${LOGIN}@
    ${output}               Set Variable    ${EMPTY}
    ${previous_log_level}   Set Variable    ${LOG_LEVEL}
    TRY
        SSHLibrary.Write        read -r -s -p 'pw: ' CONFIDENTIAL_INPUT
        SSHLibrary.Read Until   pw:
        ${previous_log_level}   Set Log Level   NONE
        SSHLibrary.Write Bare   ${secret}${\n}
        SSHLibrary.Read Until   ${ready_prompt}
        SSHLibrary.Write        ${command}
        Set Client Configuration  timeout=60
        ${output}    SSHLibrary.Read Until   ${ready_prompt}
    EXCEPT
        FAIL    Confidential input operation failed; details hidden to protect credentials.
    FINALLY
        Run Keyword And Ignore Error    SSHLibrary.Write        unset CONFIDENTIAL_INPUT
        Run Keyword And Ignore Error    SSHLibrary.Read Until   ${ready_prompt}
        Set Log Level    ${previous_log_level}
        Set Client Configuration   timeout=10
    END
    RETURN   ${output}

Elevate to superuser
    Log       Elevating to superuser   console=True
    SSHLibrary.Read
    Write     sudo su
    ${out}    SSHLibrary.Read Until Regexp    (?i)(password for .*:|root@)
    IF  'password for ${LOGIN}' in $out
        TRY
            ${previous_log_level}    Set Log Level    NONE
            Write     ${PASSWORD}
            ${out}    SSHLibrary.Read Until Regexp    root@
            Should Contain    ${out}    root@
        EXCEPT
            FAIL    Failed to elevate to superuser; details hidden to protect credentials.
        FINALLY
            Set Log Level    ${previous_log_level}
        END
    ELSE IF    'root@' not in $out
        FAIL    Failed to elevate to superuser; root prompt was not confirmed.
    END
    Log    Elevated to superuser successfully   console=True

Run Nix Shell
    [Arguments]      ${package}
    SSHLibrary.Read
    Set Client Configuration  timeout=60
    Write                     nix-shell -p ${package}
    SSHLibrary.Read Until     [nix-shell:

Log Error
    [Documentation]   Send a log about an error to Grafana
    [Arguments]    ${context}    ${message}
    Run Command    logger --priority=user.info "ROBOT_LOG (${context}): ${message} | device=${DEVICE_TYPE}, job=${JOB}"
