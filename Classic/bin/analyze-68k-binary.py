#!/usr/bin/env python3
"""
Analyze Retro68 68k MacBinary files for structural issues.

Parses the .bin MacBinary output from Retro68 builds and reports on CODE
segment sizes, jump table metrics, A5 world layout, and memory budget.
Flags potential issues that could cause emulator hangs before main().

Usage:
    analyze-68k-binary.py [--json] [--baseline FILE] [--compare FILE] [--quiet] BINARY
"""

import argparse
import json
import struct
import sys
import os
from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from typing import Optional


# --- Constants ---

A5_DISPLACEMENT_LIMIT = 32766  # signed 16-bit max
A5_WARN_THRESHOLD = 32000      # warn when below-A5 exceeds this (766 bytes of headroom)
JT_ENTRY_SIZE = 8
JT_HEADER_SIZE = 32  # 0x20
MAX_JT_ENTRIES = (A5_DISPLACEMENT_LIMIT - JT_HEADER_SIZE) // JT_ENTRY_SIZE
CODE_SEGMENT_WARN_SIZE = 500 * 1024  # 500 KB
MEMORY_WARN_PERCENT = 90


# --- Data classes ---

@dataclass
class ResourceInfo:
    type: str
    id: int
    name: str
    size: int
    data: bytes = field(repr=False, default=b'')


@dataclass
class CodeResource:
    id: int
    name: str
    size: int


@dataclass
class JumpTableInfo:
    above_a5: int
    below_a5: int
    jt_size: int
    jt_offset: int
    jt_entries: int


@dataclass
class SizeInfo:
    flags: int
    preferred_size: int
    minimum_size: int


@dataclass
class Diagnostic:
    level: str  # "WARNING" or "ERROR"
    message: str


@dataclass
class BinaryAnalysis:
    filename: str
    file_type: str
    creator: str
    code_resources: list
    total_code_size: int
    above_a5: int
    below_a5: int
    jt_size: int
    jt_entries: int
    preferred_memory: int
    minimum_memory: int
    data_size: int
    total_rela_size: int
    total_resource_size: int
    diagnostics: list = field(default_factory=list)


# --- MacBinary parser ---

def parse_macbinary(filepath):
    """Parse a MacBinary file and return (header_info, resource_fork_data)."""
    with open(filepath, 'rb') as f:
        data = f.read()

    if len(data) < 128:
        raise ValueError(f"File too small for MacBinary header: {len(data)} bytes")

    name_len = data[1]
    name = data[2:2 + name_len].decode('ascii', errors='replace')
    file_type = data[65:69].decode('ascii', errors='replace')
    creator = data[69:73].decode('ascii', errors='replace')
    data_fork_len = struct.unpack('>I', data[83:87])[0]
    rsrc_fork_len = struct.unpack('>I', data[87:91])[0]

    if rsrc_fork_len == 0:
        raise ValueError("No resource fork found in MacBinary file")

    data_fork_padded = ((data_fork_len + 127) // 128) * 128
    rsrc_offset = 128 + data_fork_padded

    if rsrc_offset + rsrc_fork_len > len(data):
        raise ValueError(
            f"Resource fork extends beyond file: offset {rsrc_offset} + "
            f"length {rsrc_fork_len} > file size {len(data)}"
        )

    rsrc_data = data[rsrc_offset:rsrc_offset + rsrc_fork_len]
    return {
        'name': name,
        'file_type': file_type,
        'creator': creator,
        'data_fork_len': data_fork_len,
        'rsrc_fork_len': rsrc_fork_len,
    }, rsrc_data


# --- Resource fork parser ---

def parse_resource_fork(rsrc_data):
    """Parse a resource fork and return a list of ResourceInfo."""
    rsrc_data_offset = struct.unpack('>I', rsrc_data[0:4])[0]
    rsrc_map_offset = struct.unpack('>I', rsrc_data[4:8])[0]

    rmap = rsrc_data[rsrc_map_offset:]
    type_list_offset = struct.unpack('>H', rmap[24:26])[0]
    name_list_offset = struct.unpack('>H', rmap[26:28])[0]

    tlist = rmap[type_list_offset:]
    num_types = struct.unpack('>h', tlist[0:2])[0] + 1

    resources = []
    offset = 2

    for _ in range(num_types):
        rtype = tlist[offset:offset + 4].decode('ascii', errors='replace')
        count = struct.unpack('>H', tlist[offset + 4:offset + 6])[0] + 1
        ref_offset = struct.unpack('>H', tlist[offset + 6:offset + 8])[0]

        rlist = tlist[ref_offset:]
        for j in range(count):
            base = j * 12
            res_id = struct.unpack('>h', rlist[base:base + 2])[0]
            name_off = struct.unpack('>h', rlist[base + 2:base + 4])[0]
            attrs_and_off = struct.unpack('>I', rlist[base + 4:base + 8])[0]
            res_data_off = attrs_and_off & 0x00FFFFFF

            # Get resource data
            rd = rsrc_data[rsrc_data_offset + res_data_off:]
            res_size = struct.unpack('>I', rd[0:4])[0]
            res_bytes = rd[4:4 + res_size]

            # Get name
            res_name = ""
            if name_off != -1:
                ndata = rmap[name_list_offset + name_off:]
                nlen = ndata[0]
                res_name = ndata[1:1 + nlen].decode('ascii', errors='replace')

            resources.append(ResourceInfo(rtype, res_id, res_name, res_size, res_bytes))

        offset += 8

    return resources


# --- Resource-specific parsers ---

def parse_code0(data):
    """Parse CODE 0 jump table header."""
    if len(data) < 16:
        return None
    above_a5 = struct.unpack('>I', data[0:4])[0]
    below_a5 = struct.unpack('>I', data[4:8])[0]
    jt_size = struct.unpack('>I', data[8:12])[0]
    jt_offset = struct.unpack('>I', data[12:16])[0]
    jt_entries = jt_size // JT_ENTRY_SIZE
    return JumpTableInfo(above_a5, below_a5, jt_size, jt_offset, jt_entries)


def parse_size_resource(data):
    """Parse SIZE resource."""
    if len(data) < 10:
        return None
    flags = struct.unpack('>H', data[0:2])[0]
    preferred = struct.unpack('>I', data[2:6])[0]
    minimum = struct.unpack('>I', data[6:10])[0]
    return SizeInfo(flags, preferred, minimum)


# --- Analysis ---

def analyze(filepath):
    """Analyze a MacBinary file and return a BinaryAnalysis."""
    header, rsrc_data = parse_macbinary(filepath)
    resources = parse_resource_fork(rsrc_data)

    # Collect CODE resources
    code_resources = []
    code0_data = None
    total_code = 0
    for r in resources:
        if r.type == 'CODE':
            code_resources.append(CodeResource(r.id, r.name, r.size))
            total_code += r.size
            if r.id == 0:
                code0_data = r.data

    code_resources.sort(key=lambda c: c.id)

    # Parse CODE 0
    jt = parse_code0(code0_data) if code0_data else None

    # Parse SIZE resource
    size_info = None
    for r in resources:
        if r.type == 'SIZE' and r.id == -1:
            size_info = parse_size_resource(r.data)
            break

    # DATA resource
    data_size = 0
    for r in resources:
        if r.type == 'DATA' and r.id == 0:
            data_size = r.size
            break

    # RELA resources
    total_rela = sum(r.size for r in resources if r.type == 'RELA')

    # Total resource size
    total_rsrc = sum(r.size for r in resources)

    analysis = BinaryAnalysis(
        filename=os.path.basename(filepath),
        file_type=header['file_type'],
        creator=header['creator'],
        code_resources=[asdict(c) for c in code_resources],
        total_code_size=total_code,
        above_a5=jt.above_a5 if jt else 0,
        below_a5=jt.below_a5 if jt else 0,
        jt_size=jt.jt_size if jt else 0,
        jt_entries=jt.jt_entries if jt else 0,
        preferred_memory=size_info.preferred_size if size_info else 0,
        minimum_memory=size_info.minimum_size if size_info else 0,
        data_size=data_size,
        total_rela_size=total_rela,
        total_resource_size=total_rsrc,
    )

    # Run diagnostic checks
    analysis.diagnostics = run_checks(analysis, jt, size_info, code_resources)

    return analysis


def run_checks(analysis, jt, size_info, code_resources):
    """Run diagnostic checks and return a list of Diagnostic."""
    diags = []

    if jt is None:
        diags.append(Diagnostic("ERROR", "No CODE 0 (jump table) found. Binary is malformed."))
    else:
        if jt.above_a5 > A5_DISPLACEMENT_LIMIT:
            diags.append(Diagnostic(
                "ERROR",
                f"Above-A5 size ({jt.above_a5:,}) exceeds 16-bit displacement "
                f"limit ({A5_DISPLACEMENT_LIMIT:,}). Jump table entries unreachable."
            ))

        if jt.below_a5 > A5_DISPLACEMENT_LIMIT:
            diags.append(Diagnostic(
                "ERROR",
                f"Below-A5 size ({jt.below_a5:,}) exceeds 16-bit displacement "
                f"limit ({A5_DISPLACEMENT_LIMIT:,}). App will hang at startup. "
                f"Reduce global data (try -fno-rtti to eliminate RTTI bloat)."
            ))
        elif jt.below_a5 > A5_WARN_THRESHOLD:
            headroom = A5_DISPLACEMENT_LIMIT - jt.below_a5
            diags.append(Diagnostic(
                "WARNING",
                f"Below-A5 size ({jt.below_a5:,}) is approaching the "
                f"{A5_DISPLACEMENT_LIMIT:,} byte limit (only {headroom:,} bytes "
                f"of headroom). Adding more globals may cause startup hang."
            ))

        if jt.jt_entries > MAX_JT_ENTRIES:
            diags.append(Diagnostic(
                "WARNING",
                f"Jump table has {jt.jt_entries:,} entries, exceeding estimated "
                f"maximum (~{MAX_JT_ENTRIES:,} for 16-bit displacement)."
            ))

    if size_info is None:
        diags.append(Diagnostic("ERROR", "No SIZE -1 resource found. App will use default memory partition."))
    else:
        total_loadable = analysis.total_code_size + analysis.data_size + analysis.total_rela_size
        pct = (total_loadable / size_info.minimum_size * 100) if size_info.minimum_size > 0 else 0
        if pct > MEMORY_WARN_PERCENT:
            diags.append(Diagnostic(
                "WARNING",
                f"Total loadable ({total_loadable:,} bytes) uses {pct:.1f}% of "
                f"minimum memory partition ({size_info.minimum_size:,} bytes)."
            ))

    for cr in code_resources:
        if cr.id != 0 and cr.size > CODE_SEGMENT_WARN_SIZE:
            name = f' "{cr.name}"' if cr.name else ''
            diags.append(Diagnostic(
                "WARNING",
                f"CODE {cr.id}{name} is {cr.size / 1024:.1f} KB -- very large single segment."
            ))

    return [asdict(d) for d in diags]


# --- Output formatting ---

def format_size(size):
    """Format a byte size as aligned columns."""
    return f"{size:>10,} bytes ({size / 1024:>7.1f} KB)"


def format_report(analysis):
    """Format a human-readable report."""
    lines = []
    lines.append(f"=== 68k Binary Analysis: {analysis.filename} ===")
    lines.append(f"Type: {analysis.file_type}  Creator: {analysis.creator}")
    lines.append("")

    # CODE resources
    lines.append("--- CODE Resources ---")
    for cr in analysis.code_resources:
        name = f' "{cr["name"]}"' if cr["name"] else ""
        tag = "  [Jump Table]" if cr["id"] == 0 else ""
        lines.append(f'  CODE {cr["id"]:>2}{name:<30} {format_size(cr["size"])}{tag}')
    lines.append(f"  {'Total CODE:':<34} {format_size(analysis.total_code_size)}")
    lines.append("")

    # Jump table
    lines.append("--- Jump Table (CODE 0) ---")
    limit = A5_DISPLACEMENT_LIMIT

    above_status = "OK" if analysis.above_a5 <= limit else "ERROR"
    if analysis.below_a5 > limit:
        below_status = "ERROR"
    elif analysis.below_a5 > A5_WARN_THRESHOLD:
        below_status = "WARNING"
    else:
        below_status = "OK"
    jt_status = "OK" if analysis.jt_entries <= MAX_JT_ENTRIES else "WARNING"

    lines.append(f"  Above A5: {analysis.above_a5:>8,} bytes  (limit: {limit:,})   {above_status}")
    lines.append(f"  Below A5: {analysis.below_a5:>8,} bytes  (limit: {limit:,})   {below_status}")
    lines.append(f"  JT size:  {analysis.jt_size:>8,} bytes")
    lines.append(f"  JT entries: {analysis.jt_entries:>6,}         (max ~{MAX_JT_ENTRIES:,})      {jt_status}")
    lines.append("")

    # Memory partition
    lines.append("--- Memory Partition (SIZE -1) ---")
    if analysis.preferred_memory > 0:
        lines.append(f"  Preferred: {format_size(analysis.preferred_memory)}")
        lines.append(f"  Minimum:   {format_size(analysis.minimum_memory)}")
    else:
        lines.append("  Not found!")
    lines.append("")

    # Data
    lines.append("--- Data ---")
    lines.append(f"  DATA 0:    {format_size(analysis.data_size)}")
    lines.append(f"  RELA total:{format_size(analysis.total_rela_size)}")
    lines.append("")

    # Memory budget
    total_loadable = analysis.total_code_size + analysis.data_size + analysis.total_rela_size
    lines.append("--- Memory Budget ---")
    lines.append(f"  Total loadable:    {format_size(total_loadable)}")
    if analysis.minimum_memory > 0:
        pct = total_loadable / analysis.minimum_memory * 100
        lines.append(f"  Minimum partition: {format_size(analysis.minimum_memory)}")
        status = "OK" if pct <= MEMORY_WARN_PERCENT else "WARNING"
        lines.append(f"  Usage: {pct:.1f}%  {status}")
    lines.append("")

    # Diagnostics
    errors = [d for d in analysis.diagnostics if d["level"] == "ERROR"]
    warnings = [d for d in analysis.diagnostics if d["level"] == "WARNING"]

    if analysis.diagnostics:
        lines.append("--- Diagnostics ---")
        for d in analysis.diagnostics:
            lines.append(f'  [{d["level"]}] {d["message"]}')
        lines.append("")

    lines.append(f"Result: {len(warnings)} warning(s), {len(errors)} error(s)")

    return "\n".join(lines)


def format_quiet(analysis):
    """Format only warnings and errors."""
    lines = []
    for d in analysis.diagnostics:
        lines.append(f'[{d["level"]}] {d["message"]}')

    errors = sum(1 for d in analysis.diagnostics if d["level"] == "ERROR")
    warnings = sum(1 for d in analysis.diagnostics if d["level"] == "WARNING")

    if errors or warnings:
        lines.append(f"68k analysis: {warnings} warning(s), {errors} error(s) [{analysis.filename}]")
    return "\n".join(lines)


# --- Baseline comparison ---

def save_baseline(analysis, filepath):
    """Save analysis as a JSON baseline file."""
    baseline = {
        "version": 1,
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "filename": analysis.filename,
        "above_a5": analysis.above_a5,
        "below_a5": analysis.below_a5,
        "jt_entries": analysis.jt_entries,
        "jt_size": analysis.jt_size,
        "code_resources": analysis.code_resources,
        "data_size": analysis.data_size,
        "total_code_size": analysis.total_code_size,
        "total_rela_size": analysis.total_rela_size,
        "preferred_memory": analysis.preferred_memory,
        "minimum_memory": analysis.minimum_memory,
    }
    with open(filepath, 'w') as f:
        json.dump(baseline, f, indent=2)


def compare_baseline(analysis, baseline_path):
    """Compare analysis against a saved baseline. Returns list of comparison messages."""
    with open(baseline_path) as f:
        baseline = json.load(f)

    messages = []

    def check_delta(name, current, previous, is_error_metric=False):
        if previous == 0:
            return
        delta = current - previous
        pct = abs(delta) / previous * 100
        if pct > 10:
            direction = "grew" if delta > 0 else "shrank"
            level = "WARNING"
            messages.append(
                f"[{level}] {name} {direction} by {abs(delta):,} bytes "
                f"({pct:.1f}%): {previous:,} -> {current:,}"
            )

    check_delta("Above A5", analysis.above_a5, baseline.get("above_a5", 0), True)
    check_delta("Below A5", analysis.below_a5, baseline.get("below_a5", 0))
    check_delta("JT entries", analysis.jt_entries, baseline.get("jt_entries", 0))
    check_delta("Total CODE", analysis.total_code_size, baseline.get("total_code_size", 0))
    check_delta("DATA", analysis.data_size, baseline.get("data_size", 0))

    # Compare individual CODE segments
    baseline_codes = {c["id"]: c for c in baseline.get("code_resources", [])}
    for cr in analysis.code_resources:
        cid = cr["id"]
        if cid in baseline_codes:
            check_delta(f'CODE {cid}', cr["size"], baseline_codes[cid]["size"])
        else:
            messages.append(f'[WARNING] New CODE segment: CODE {cid} ({cr["size"]:,} bytes)')

    for cid in baseline_codes:
        if cid not in {c["id"] for c in analysis.code_resources}:
            messages.append(f'[WARNING] Removed CODE segment: CODE {cid}')

    if not messages:
        messages.append(
            f"No significant changes from baseline "
            f"({baseline.get('timestamp', 'unknown')})"
        )

    return messages


# --- Main ---

def main():
    parser = argparse.ArgumentParser(
        description="Analyze Retro68 68k MacBinary files for structural issues."
    )
    parser.add_argument("binary", metavar="BINARY", help="Path to .bin MacBinary file")
    parser.add_argument("--json", action="store_true", help="Output as JSON")
    parser.add_argument("--baseline", metavar="FILE", help="Save analysis as baseline JSON")
    parser.add_argument("--compare", metavar="FILE", help="Compare against saved baseline")
    parser.add_argument("--quiet", action="store_true", help="Only show warnings and errors")

    args = parser.parse_args()

    if not os.path.exists(args.binary):
        print(f"Error: File not found: {args.binary}", file=sys.stderr)
        sys.exit(2)

    try:
        analysis = analyze(args.binary)
    except (ValueError, struct.error) as e:
        print(f"Error parsing binary: {e}", file=sys.stderr)
        sys.exit(2)

    # Output
    if args.json:
        print(json.dumps(asdict(analysis), indent=2))
    elif args.quiet:
        output = format_quiet(analysis)
        if output:
            print(output)
    else:
        print(format_report(analysis))

    # Baseline operations
    if args.baseline:
        save_baseline(analysis, args.baseline)
        if not args.quiet:
            print(f"\nBaseline saved to: {args.baseline}")

    if args.compare:
        if not os.path.exists(args.compare):
            print(f"Warning: Baseline not found: {args.compare}", file=sys.stderr)
        else:
            messages = compare_baseline(analysis, args.compare)
            if not args.json:
                print("\n--- Baseline Comparison ---")
                for msg in messages:
                    print(f"  {msg}")

    # Exit code
    has_errors = any(d["level"] == "ERROR" for d in analysis.diagnostics)
    has_warnings = any(d["level"] == "WARNING" for d in analysis.diagnostics)

    if has_errors:
        sys.exit(2)
    elif has_warnings:
        sys.exit(1)
    else:
        sys.exit(0)


if __name__ == '__main__':
    main()
