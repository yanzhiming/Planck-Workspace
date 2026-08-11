#!/usr/bin/env python3
"""Decode the QTI Chromatix GC5025 sensor binary used by MateBook E 2019.

This decoder targets the fixed-record Chromatix container version found in
qccamfrontsensor850.inf_arm64_33c1d135841ceed3/gc5025sensor.bin.
"""

from __future__ import annotations

import argparse
import csv
import re
import struct
from pathlib import Path


META_START = 0x50
META_END = 0x8AD0
DATA_START = 0x8AD4
META_RECORD_SIZE = 0x40
REG_SETTING_SIZE = 34

POWER_TYPES = {
    0: "MCLK",
    1: "VANA",
    2: "VDIG",
    3: "VIO",
    4: "VAF",
    5: "VAF_PWDM",
    6: "CUSTOM_REG1",
    7: "CUSTOM_REG2",
    8: "RESET",
    9: "STANDBY",
    10: "CUSTOM_GPIO1",
    11: "CUSTOM_GPIO2",
}


def u16(data: bytes, offset: int) -> int:
    return struct.unpack_from("<H", data, offset)[0]


def u32(data: bytes, offset: int) -> int:
    return struct.unpack_from("<I", data, offset)[0]


def f32(data: bytes, offset: int) -> float:
    return struct.unpack_from("<f", data, offset)[0]


def f64(data: bytes, offset: int) -> float:
    return struct.unpack_from("<d", data, offset)[0]


def metadata(data: bytes) -> list[dict[str, int | str]]:
    records = []
    for index, offset in enumerate(range(META_START, META_END, META_RECORD_SIZE)):
        name = data[offset + 8:offset + 0x38].split(b"\0", 1)[0].decode("ascii")
        records.append({
            "index": index,
            "name": name,
            "data_offset": u32(data, offset + 0x3C),
        })
    return records


def field(records: list[dict[str, int | str]], name: str, occurrence: int = 0) -> dict[str, int | str]:
    matches = [record for record in records if record["name"] == name]
    return matches[occurrence]


def power_sequence(data: bytes, offset: int, count: int) -> list[tuple[int, int, int]]:
    absolute = DATA_START + offset
    return [struct.unpack_from("<III", data, absolute + index * 12) for index in range(count)]


def register_table(data: bytes, reg_offset: int, value_offset: int,
                   count: int, table: str) -> list[dict[str, int | str]]:
    result = []
    for index in range(count):
        address = u16(data, DATA_START + reg_offset + index * REG_SETTING_SIZE + 2)
        value = u32(data, DATA_START + value_offset + index * 8)
        delay = u32(data, DATA_START + value_offset + index * 8 + 4)
        result.append({
            "table": table,
            "index": index,
            "address": address,
            "value": value,
            "delay_us": delay,
        })
    return result


def linux_global_table(path: Path) -> list[dict[str, int | str]]:
    text = path.read_text()
    match = re.search(
        r"^static const struct regval gc5025_global_regs\[\] = \{(.*?)^\};",
        text,
        re.S | re.M,
    )
    if not match:
        raise ValueError("active gc5025_global_regs table not found")
    entries = []
    for address, value in re.findall(
        r"^\s*\{\s*(0x[0-9a-fA-F]+)\s*,\s*(0x[0-9a-fA-F]+|GC5025_MODE_SW_STANDBY)\s*\}",
        match.group(1),
        re.M,
    ):
        entries.append({
            "address": int(address, 16),
            "value": 0x01 if value == "GC5025_MODE_SW_STANDBY" else int(value, 16),
        })
    return entries


def paged(entries: list[dict[str, int | str]]) -> dict[tuple[int, int], int]:
    page = 0
    result = {}
    for entry in entries:
        address = int(entry["address"])
        value = int(entry["value"])
        if address == 0xFE:
            page = value
        else:
            result[(page, address)] = value
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("linux_driver", type=Path)
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()

    data = args.binary.read_bytes()
    if not data.startswith(b"QTI Chromatix Header"):
        raise ValueError("not a QTI Chromatix binary")
    if len(data) != 47626:
        raise ValueError(f"unexpected binary size: {len(data)}")

    records = metadata(data)
    resolution_offset = int(field(records, "resolutionData")["data_offset"])
    lane_assign_record = field(records, "laneAssign")
    lane_assign_index = int(lane_assign_record["index"])
    lane_assign_offset = int(lane_assign_record["data_offset"])
    lane_assign_size = int(records[lane_assign_index + 1]["data_offset"]) - lane_assign_offset

    resolution = DATA_START + resolution_offset
    mode_info = {
        "line_length": u32(data, resolution + 0x0C),
        "frame_length": u32(data, resolution + 0x10),
        "output_pixel_clock": u32(data, resolution + 0x1C),
        "frame_rate": f64(data, resolution + 0x28),
        "lane_count": u32(data, resolution + 0x30),
        "downscale_factor": f32(data, resolution + 0x34),
        "settle_time_ns": u32(data, resolution + 0x38),
        "is_3phase": u32(data, resolution + 0x3C),
        "lane_assign_size": lane_assign_size,
    }
    total_data_rate = mode_info["output_pixel_clock"] * 10
    per_lane_data_rate = total_data_rate // mode_info["lane_count"]
    dphy_link_frequency = per_lane_data_rate // 2

    power_up_record = field(records, "powerSetting", 0)
    power_down_record = field(records, "powerSetting", 1)
    power_up = power_sequence(data, int(power_up_record["data_offset"]), 8)
    power_down = power_sequence(data, int(power_down_record["data_offset"]), 6)

    tables = []
    tables += register_table(data, 0x1A23, 0x2925, 113, "init")
    tables += register_table(data, 0x04E7, 0x153D, 123, "mode-2592x1944")
    tables += register_table(data, 0x191B, 0x195F, 2, "stream-on")
    tables += register_table(data, 0x196F, 0x19B3, 2, "stream-off")

    args.output_dir.mkdir(parents=True, exist_ok=True)
    csv_path = args.output_dir / "gc5025-windows-registers.csv"
    with csv_path.open("w", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=("table", "index", "address", "value", "delay_us"))
        writer.writeheader()
        for entry in tables:
            writer.writerow({
                **entry,
                "address": f"0x{int(entry['address']):02x}",
                "value": f"0x{int(entry['value']):02x}",
            })

    windows_mode = [entry for entry in tables if entry["table"] == "mode-2592x1944"]
    linux_mode = linux_global_table(args.linux_driver)
    windows_paged = paged(windows_mode)
    linux_paged = paged(linux_mode)
    keys = sorted(set(windows_paged) | set(linux_paged))

    report_path = args.output_dir / "gc5025-windows-decode.md"
    with report_path.open("w") as output:
        output.write("# Windows GC5025 sensor binary decode\n\n")
        output.write(f"Source: `{args.binary}`\n\n")
        output.write("## CSI mode\n\n")
        output.write("| Field | Decoded value |\n|---|---:|\n")
        for key, value in mode_info.items():
            output.write(f"| `{key}` | `{value}` |\n")
        output.write("\n`laneAssign` occupies zero bytes, so the module file leaves it unspecified and the Windows driver uses its default lane mapping.\n\n")
        output.write("No standalone `dataRate` field exists in this binary version. Qualcomm defines `outputPixelClock` as total sensor data rate divided by bits per pixel. For RAW10 over two D-PHY lanes, the decoded values imply:\n\n")
        output.write(f"- Total data rate: `{total_data_rate}` bit/s\n")
        output.write(f"- Per-lane data rate: `{per_lane_data_rate}` bit/s\n")
        output.write(f"- D-PHY DDR/link clock: `{dphy_link_frequency}` Hz\n\n")
        output.write("These three values are derived from the decoded mode fields, not stored as standalone fields in the binary. Linux currently advertises 432 MHz link frequency (864 Mbit/s per lane), while the old source comment says 656 Mbit/s per lane; neither matches the Windows-derived 720 MHz / 1.44 Gbit/s-per-lane setting.\n\n")

        for title, sequence in (("Power up", power_up), ("Power down", power_down)):
            output.write(f"## {title}\n\n")
            output.write("| Step | Type | Value | Delay (ms) |\n|---:|---|---:|---:|\n")
            for index, (kind, value, delay) in enumerate(sequence):
                output.write(f"| {index} | `{POWER_TYPES.get(kind, f'UNKNOWN_{kind}')}` | `{value}` | `{delay}` |\n")
            output.write("\n")

        for table_name in ("init", "mode-2592x1944", "stream-on", "stream-off"):
            output.write(f"## Register table: {table_name}\n\n")
            output.write("| # | Address | Value | Delay (us) |\n|---:|---:|---:|---:|\n")
            for entry in (item for item in tables if item["table"] == table_name):
                output.write(f"| {entry['index']} | `0x{int(entry['address']):02x}` | `0x{int(entry['value']):02x}` | {entry['delay_us']} |\n")
            output.write("\n")

        output.write("## Windows mode versus Linux `gc5025_global_regs`\n\n")
        output.write("This comparison uses the final value for each `(page, address)` pair.\n\n")
        output.write("| Page | Address | Windows | Linux | Result |\n|---:|---:|---:|---:|---|\n")
        for page, address in keys:
            win = windows_paged.get((page, address))
            lin = linux_paged.get((page, address))
            if win == lin:
                continue
            win_text = "—" if win is None else f"0x{win:02x}"
            lin_text = "—" if lin is None else f"0x{lin:02x}"
            result = "Windows only" if lin is None else "Linux only" if win is None else "different"
            output.write(f"| `0x{page:02x}` | `0x{address:02x}` | `{win_text}` | `{lin_text}` | {result} |\n")

    print(report_path)
    print(csv_path)


if __name__ == "__main__":
    main()
