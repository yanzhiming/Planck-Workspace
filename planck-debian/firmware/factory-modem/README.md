# Huawei Planck factory modem data

These images were read from the factory-labeled partitions on the device at
`10.0.0.193` on 2026-07-18. They are the source data required by
`scripts/install-factory-modem.sh`.

| File | Source partition | Size | SHA-256 |
| --- | --- | ---: | --- |
| `modemst1.img` | `modemst1` (`/dev/sdg2`) | 2097152 | `5fe27d35c0fd9a85c319026c544258978c2c7629f1fae60c7133d1eed9710784` |
| `modemst2.img` | `modemst2` (`/dev/sdg3`) | 2097152 | `15fc56bd9b4d9d5e73dee12d97c1073b4d8d9309f15ecfc1761bf23219d50bc6` |
| `fsg.img` | `fsg` (`/dev/sdg4`) | 2097152 | `68448a4f278959bade55d779c606dbac4c3b73f81d1577fb1213bf5e0d4bb2a9` |
| `fsc.img` | `fsc` (`/dev/sdg5`) | 131072 | `fa43239bcee7b97ca62f007cc68487560a39e19f74f3dde7486db3f98df8e471` |

The `fsc` partition is factory-provided and all-zero; it is intentionally
kept at its original size rather than replaced with a fabricated image.

To install these files into a rootfs:

```bash
scripts/install-factory-modem.sh \
  firmware/factory-modem \
  path/to/rootfs
```
