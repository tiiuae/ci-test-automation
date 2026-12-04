# Robot Framework Resource Layout Proposal

## Motivation

The resource directory has grown and is getting more difficult to use and maintain. This proposal
groups related resources into folders, splits larger resource files, and moves keywords from
`common_keywords.resource` into more focused resources.

Entry points are proposed for GUI, serial, and SSH, where suites can import a category at once. The
network, security, and performance resources remain separate within their folders.

## Proposed layout

This is a first draft written with help from AI. Changes should be done one resource group at a time.
We don't need to implement all groups, but I think at least GUI, serial, SSH and performance groups
would make sense. Ideas for improvements are of course welcome.

The GUI resource split is implemented on this branch. Its entry point is imported by GUI suites and
other resources that need GUI keywords.

```text
Robot-Framework/resources/
├── gui.resource                              # Entry point; imports gui/
├── gui/
│   ├── interaction_keywords.resource         # From gui_keywords.resource: interactions, dialogs, and text editor actions
│   ├── screen_recording_keywords.resource    # From gui_keywords.resource: screen recording and video handling
│   ├── screenshot_keywords.resource          # From gui_keywords.resource: screenshots, visual detection, diffs, and cleanup tracking
│   ├── session_keywords.resource             # From gui_keywords.resource: login, logout, lock, and session state
│   └── ydotool_keywords.resource             # From gui_keywords.resource: keyboard, mouse, ydotool control, and confidential password entry
│
├── network/
│   ├── bluetooth.resource                    # Bluetooth keywords
│   └── wifi_keywords.resource                # Wi-Fi keywords
│
├── performance/
│   ├── boot_time_keywords.resource           # From boot_time_keywords.resource: boot-time keywords
│   ├── measurement_keywords.resource         # From measurement_keywords.resource: measurement keywords
│   ├── mem_recording_keywords.resource       # From mem_recording_keywords.resource: memory recording
│   ├── performance_data_processing.resource  # From performance_data_processing.resource: library setup
│   └── performance_keywords.resource         # From performance_keywords.resource: performance keywords
│
├── security/
│   ├── blacklist_keywords.resource           # From security_blacklist_keywords.resource: blacklist keywords
│   └── killswitch_keywords.resource          # From common_keywords.resource: kill-switch state
│
├── serial.resource                           # Entry point replacing serial_keywords.resource; imports serial/
├── serial/
│   ├── connection_keywords.resource          # From serial_keywords.resource: connection keywords
│   ├── command_keywords.resource             # From serial_keywords.resource: command keywords
│   └── diagnostics_keywords.resource         # From serial_keywords.resource: diagnostics
│
├── ssh.resource                              # Entry point replacing ssh_keywords.resource; imports ssh/
├── ssh/
│   ├── command_keywords.resource             # From common_keywords.resource: Run Command
│   ├── availability_keywords.resource        # From ssh_keywords.resource: availability and recovery
│   └── connection_keywords.resource          # From ssh_keywords.resource: connection, VM, and shell
│
├── environment_keywords.resource             # From common_keywords.resource: system and environment keywords
├── process_keywords.resource                 # From common_keywords.resource: process checks and diagnostics
├── logging_keywords.resource                 # Add Log Error and Grafana keywords to existing resource
├── time_keywords.resource                    # Add wait, timestamp, and boot-time helpers to existing resource
├── vm_keywords.resource                      # From virtualization_keywords.resource: PCI passthrough;
│                                             # from common_keywords.resource: VM list and restart
│
├── active-directory.resource                 # Remains intact
├── app_keywords.resource                     # Remains intact
├── audio_and_video_keywords.resource         # Remains intact
├── device_control.resource                   # Remains intact
├── file_keywords.resource                    # Remains intact
├── gui-vm_keywords.resource                  # Remains intact
├── service_keywords.resource                 # Remains intact
├── setup_keywords.resource                   # Includes GUI icon setup helpers
└── update_keywords.resource                  # Remains intact
```
