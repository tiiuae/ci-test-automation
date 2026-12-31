# Add/Remove info when changes in SKIPs/Tags Added/Removed

## Active SKIPS

| DATE SET   | TEST CASE                                             | TICKET / Additional Data                                                | Error Log Context      |
| ---------- | ----------------------------------------------------- | ----------------------------------------------------------------------- | ---------------------- |
| 14.12.2026 | Check Grafana log forwarding after disconnected state | SSRCSP-8202                                                             | Rate limit             |
| 04.12.2026 | Closing Window Header Follows Focus                   | SSRCSP-9281                                                             | (Fails every time)     |
| 02.12.2026 | Log in after reboot (storeDisk)                       | SSRCSP-9328                                                             | StoreDisk login        |
| 02.12.2026 | Reboot from power menu (Darter)                       | Skip if SwitchBot retry delay alone explains exceeding the reboot limit | SwitchBot retry delay  |
| 01.12.2026 | Account lockout after failed GUI login                | SSRCSP-9341                                                             | Faillock failure       |
| 27.11.2026 | New Window Header Follows Focus                       | SSRCSP-9281                                                             | (Fails every time)     |
| 23.11.2026 | Check Grafana logs                                    | SSRCSP-8202                                                             | Rate limit             |
| 18.11.2026 | Check device id (AGX)                                 | SSRCSP-9287                                                             | AGX Device ID          |
| 18.11.2026 | Check net-vm hostname (AGX)                           | SSRCSP-9287                                                             | AGX Hostname           |
| 13.11.2026 | Non-gui app tests (storeDisk)                         | SSRCSP-9250                                                             | StoreDisk app window   |
| 11.11.2026 | Reboot / Shutdown from power menu                     | SSRCSP-9231                                                             | Gui-vm timeout         |
| 09.11.2026 | Verify brightness persisted                           | SSRCSP-9214                                                             | Brightness persistence |
| 20.07.2026 | nvpmodel check test (Orins)                           | SSRCSP-8712                                                             | (Fails every time)     |
| 11.02.2026 | Check device id (storeDisk)                           | SSRCSP-7997                                                             | (Fails every time)     |
| 11.02.2026 | Check net-vm hostname (storeDisk)                     | SSRCSP-7997                                                             | (Fails every time)     |
| 16.09.2025 | Check systemctl status in every VM                    | [List of skips](/Robot-Framework/test-suites/functional-tests/vm.robot) | Systemctl status       |

## TAGs removed

| DATE SET   | TEST CASE (removed tag)                   | TICKET / Additional Data                                              |
| ---------- | ----------------------------------------- | --------------------------------------------------------------------- |
| 29.12.2026 | FileIO read isolation test (lenovo-x1)    | Lenovo-X1 results are meaningless because of high random variation    |
| 24.04.2026 | Rebuild tests (regression)                | Rebuild tests do not work properly with signed images                 |
| 27.02.2026 | Measure Soft Boot Time (darter-pro)       | Test removed because the Enter finger causes inaccuracy to the result |
| 03.09.2025 | Performance/network suite (all orin tags) | iperf is not available on Orins                                       |

## Workarounds

| DATE SET   | TEST CASE / KEYWORD                                   | TICKET / Additional Data                                                                               | Error Log Context                 |
| ---------- | ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------ | --------------------------------- |
| 31.12.2026 | Start screen recording                                | Fall back to direct recording on `eDP-1` if portal recording fails to start                            | Screen recording                  |
| 30.12.2026 | Soft Reboot Device And Connect                        | Hard reboot the device if soft reboot fails                                                            | Soft reboot failed                |
| 28.12.2026 | Check Grafana log forwarding after disconnected state | Use hard reboot instead of soft reboot for Orins to prevent USB SSD detection failure at reboot.       |                                   |
| 17.12.2026 | Start app via GUI                                     | Retry search input once if OCR of the search field does not match the requested app name               | App Library search text not found |
| 10.12.2026 | Start Suspend Diagnostics                             | Capture UART with kernel INFO messages to investigate intermittent Darter Pro Prod suspend failures    |                                   |
| 11.11.2026 | Hard Reboot Device And Connect                        | Press ON twice if laptop did not boot after first press                                                | ON pressed twice                  |
| 16.10.2026 | Try To Recover SSH Connection Via Serial              | In Check If Device Is Available restart net-vm if only serial is available after reboot                | SSH recovery                      |
| 04.09.2026 | Account lockout after failed GUI login                | Tolerate one missed faillock increment                                                                 | Account lockout                   |
| 27.08.2026 | VM memory usage snapshot                              | Orin AGX ghaf-host has 0 total swap memory. Ignore swap low limit check in this case.                  |                                   |
| 17.07.2026 | Log out with loginctl                                 | Log out all testuser sessions if the are many on seat (controlling the screen) (probably a Cosmic bug) | Multiple sessions                 |
| 30.06.2026 | Unlock account and login                              | Try to login twice after unlocking, first login after unlocking the account fails                      |                                   |
| 22.06.2026 | Set RTC time                                          | SSRCSP-8622, separate command for Lenovo X1                                                            |                                   |
| 29.01.2026 | Reboot Orin if ssh connection dropped                 | This keyword is a workaround for the SSH connection dropping on Orin, reboots and connect again        | Orin connection dropped           |
