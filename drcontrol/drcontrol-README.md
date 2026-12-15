# DRControl

DRControl controls Denkovi USB relay boards over FTDI. The development shell provides DRControl 0.14 with the relay
mappings used by the recovery sequence, plus `lsusb`.

## Run with the repository flake

From the repository root, enter the development shell:

```sh
nix develop
```

List connected FTDI devices and inspect relay states, replacing `SERIAL` with the relay board's serial number:

```sh
sudo "$(command -v drcontrol.py)" -l
sudo "$(command -v drcontrol.py)" -d SERIAL -r all -c state
```

Run the Orin recovery sequence from the repository root. The `env PATH="$PATH"` preserves the development shell tools
when running the script with `sudo`:

```sh
sudo env PATH="$PATH" ./drcontrol/orin_recovery_mode.sh -s SERIAL
```

## Manual relay control

Use `-r 1` through `-r 8`, or `all`, and choose `on`, `off`, or `state`:

```sh
sudo "$(command -v drcontrol.py)" -d SERIAL -r 1 -c on
sudo "$(command -v drcontrol.py)" -d SERIAL -r 1 -c off
sudo "$(command -v drcontrol.py)" -d SERIAL -r 1 -c state
```
