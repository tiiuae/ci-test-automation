# Add/Remove info when changes in SKIPs/Tags Added/Removed

## Active SKIPS

| DATE SET   | TEST CASE                              | TICKET / Additional Data                                                | Error Log Context      |
| ---------- | -------------------------------------- | ----------------------------------------------------------------------- | ---------------------- |
| 02.12.2026 | Log in after reboot (storeDisk)        | SSRCSP-9328                                                             | StoreDisk login        |
| 02.12.2026 | Reboot from power menu (Darter)        | Skip if SwitchBot retry delay alone explains exceeding the reboot limit | SwitchBot retry delay  |
| 01.12.2026 | Account lockout after failed GUI login | SSRCSP-9341                                                             | Faillock failure       |
| 27.11.2026 | New Window Header Follows Focus        | SSRCSP-9281                                                             |                        |
| 23.11.2026 | Check Grafana logs                     | SSRCSP-8202                                                             | Rate limit             |
| 18.11.2026 | Check device id (AGX)                  | SSRCSP-9287                                                             | AGX Device ID          |
| 18.11.2026 | Check net-vm hostname (AGX)            | SSRCSP-9287                                                             | AGX Hostname           |
| 13.11.2026 | Non-gui app tests (storeDisk)          | SSRCSP-9250                                                             | StoreDisk app window   |
| 11.11.2026 | Reboot / Shutdown from power menu      | SSRCSP-9231                                                             | Gui-vm timeout         |
| 09.11.2026 | Verify brightness persisted            | SSRCSP-9214                                                             | Brightness persistence |
| 19.10.2026 | GUI App tests                          | SSRCSP-9093                                                             | Waypipe socket         |
| 26.08.2026 | Verify Gala is loaded                  | SSRCSP-8855                                                             | Slow Gala              |
| 20.07.2026 | nvpmodel check test (Orins)            | SSRCSP-8712                                                             | (Fails every time)     |
| 11.02.2026 | Check device id (storeDisk)            | SSRCSP-7997                                                             | (Fails every time)     |
| 11.02.2026 | Check net-vm hostname (storeDisk)      | SSRCSP-7997                                                             | (Fails every time)     |
| 16.09.2025 | Check systemctl status in every VM     | [List of skips](/Robot-Framework/test-suites/functional-tests/vm.robot) | Systemctl status       |

## TAGs removed

| DATE SET   | TEST CASE (removed tag)                   | TICKET / Additional Data                                              |
| ---------- | ----------------------------------------- | --------------------------------------------------------------------- |
| 24.04.2026 | Rebuild tests (regression)                | Rebuild tests do not work properly with signed images                 |
| 27.02.2026 | Measure Soft Boot Time (darter-pro)       | Test removed because the Enter finger causes inaccuracy to the result |
| 03.09.2025 | Performance/network suite (all orin tags) | iperf is not available on Orins                                       |

## Workarounds

| DATE SET   | TEST CASE / KEYWORD                      | TICKET / Additional Data                                                                               | Error Log Context       |
| ---------- | ---------------------------------------- | ------------------------------------------------------------------------------------------------------ | ----------------------- |
| 27.11.2026 | Check logging rate against history       | SSRCSP-9256, ignore gui-vm logs on Orin host                                                           |                         |
| 24.11.2026 | Check all VMs are running                | SSRCSP-9256, check GUI_VM with warning on Orin                                                         |                         |
| 16.11.2026 | Soft Reboot Device And Connect           | SSRCSP-9256, extend Orin reconnection time from 60 to 90 seconds                                       |                         |
| 16.11.2026 | Check SPIRE agent count                  | SSRCSP-9256, allow one extra spire agent for Orins because there might be one running in gui-vm        |                         |
| 16.11.2026 | Get VM list                              | SSRCSP-9256, gui-vm is removed from the list on Orins                                                  |                         |
| 16.11.2026 | Start screen recording                   | SSRCSP-9253, record screen directly without portal                                                     |                         |
| 11.11.2026 | Hard Reboot Device And Connect           | Press ON twice if laptop did not boot after first press                                                | ON pressed twice        |
| 16.10.2026 | Try To Recover SSH Connection Via Serial | In Check If Device Is Available restart net-vm if only serial is available after reboot                | SSH recovery            |
| 04.09.2026 | Account lockout after failed GUI login   | Tolerate one missed faillock increment                                                                 | Account lockout         |
| 27.08.2026 | VM memory usage snapshot                 | Orin AGX ghaf-host has 0 total swap memory. Ignore swap low limit check in this case.                  |                         |
| 17.07.2026 | Log out with loginctl                    | Log out all testuser sessions if the are many on seat (controlling the screen) (probably a Cosmic bug) | Multiple sessions       |
| 30.06.2026 | Unlock account and login                 | Try to login twice after unlocking, first login after unlocking the account fails                      |                         |
| 22.06.2026 | Set RTC time                             | SSRCSP-8622, separate command for Lenovo X1                                                            |                         |
| 17.06.2026 | Verify service status                    | SSRCSP-8662, welcome check disabled                                                                    | (Failing part skipped)  |
| 29.01.2026 | Reboot Orin if ssh connection dropped    | This keyword is a workaround for the SSH connection dropping on Orin, reboots and connect again        | Orin connection dropped |
| 27.01.2026 | Verify shutdown via serial               | Shutdown is checked via network if shutdown log was not found in serial output                         |                         |
