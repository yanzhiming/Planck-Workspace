# Planck Firmware

This directory contains the firmware required by the tested MateBook E 2019
kernel deployment. Files are arranged using their target paths below
`/usr/lib/firmware`.

Included groups:

- `qcom/sdm850/HUAWEI/AL09/`: MPSS/DSP, IPA, QSEECOM-related and WCN3990 Wi-Fi firmware
- `qca/`: WCN3990 Bluetooth patch and NVM
- `qcom/`: A630 GPU firmware
- `regulatory.db` and `regulatory.db.p7s`: wireless regulatory database
- `ath10k/WCN3990/hw1.0/wlanmdsp.mbn` and `wlanmdsp.mbn`: compatibility paths used by the Planck deployment

Run the verification command from the project root:

```bash
sha256sum -c firmware/SHA256SUMS
```

The files were collected from the local vendor recovery/FileRepository and
validated on the Planck device. They are redistributed here only for this local
hardware project; check applicable vendor licensing before publishing them.
