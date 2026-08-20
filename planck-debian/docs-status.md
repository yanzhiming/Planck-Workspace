# Hardware Status

Validated on Huawei MateBook E 2019 / Planck with the 6.18.2 Planck kernel. The
current project build release is
`6.18.2-planck-dirty` (planck/6.18.2-port):

- device tree, EC, battery, UCSI and DP HPD
- display, touch, GNOME and Wayland
- WCN3990 Wi-Fi with `wlanmdsp.mbn`
- WCN3990 Bluetooth, including BlueZ adapter enumeration
- QRTR `tqftpserv` firmware service and Planck `rmtfs` OEM FSG mapping
- QSEECOM, QRTR, IPA, UFS and basic input
- WCD9340 audio, internal microphones and WSA881x SoundWire speaker PCM

Bluetooth validation:

```text
btmgmt: Index list with 1 item
bluetoothctl: Controller 39:90:21:64:07:00 planck [default]
```

Remaining work:

- modem enable and mobile network registration remain blocked by `DeviceNotReady`
- SIM PIN2/fixed-dialing state must be resolved without guessing the PIN2
- WSA881x stereo speaker playback and GNOME Speaker profile validated; the
  PipeWire speaker node must use native S16LE/48 kHz to avoid corrupted output
- cameras and suspend/resume need hardware testing
