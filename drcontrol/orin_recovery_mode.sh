#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2022-2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

############################################################################################################################

# Script for setting Nvidia Orin to recovery mode with Denkovi relay board
# Script using drcontrol.py for controlling relays to mimic pushing recovery and reset buttons to get device to recovery mode

############################################################################################################################

##### Functions

help(){
    echo "Options:"
    echo ""
    echo "-s, device serial number, example -s DAE005kM"
    echo "-h, Help message for command line options"
    exit 1
}

#############
# Main
#############

# Check if no arguments given
if [ $# -eq 0 ]; then
    help
fi

# Check if more than 2 positional arguments given
if ! [ -z "$3" ]; then
    help
fi

# Handling optional arguments
while getopts ":hs" opt; do
    case $opt in
       h)  help ;;
       s)  
           if [ -z "$2" ]; then
               help
           fi
           echo "Given serial number: $2";;
      \?)  help ;;
      
    esac
done

# "push" Orin buttons to get device on recovery mode using drcontrol.py script
drcontrol.py -d "$2" -r 5 -c on
sleep 3
drcontrol.py -d "$2" -r 1 -c on
sleep 3
drcontrol.py -d "$2" -r 1 -c off
sleep 1
drcontrol.py -d "$2" -r 5 -c off
sleep 3

# Check that device is on recovery mode
output=$(lsusb | grep "NVIDIA Corp. APX")
if [[ $output == *"NVIDIA Corp. APX"* ]]; then
    echo "Orin is on recovery mode!"
else
    echo "Orin is not on recovery mode!" ; exit 1
fi
