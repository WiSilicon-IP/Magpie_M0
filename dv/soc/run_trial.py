#!/usr/bin/python3.12
"""Compile the ROM and run the M0 cold-boot integration test."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rom-only', action='store_true')
    variants = parser.add_mutually_exclusive_group()
    variants.add_argument('--fpga', action='store_true', help='build and test the PYNQ-Z2 ROM')
    variants.add_argument('--reference', action='store_true', help='build or model-test the Xilinx IP interoperability ROM')
    variants.add_argument('--irq', action='store_true',
                          help='fast interrupt / Smrnmi NMI directed test (dv/soc/fw/irq_nmi.S, tb_m0_irq)')
    parser.add_argument('--dcls', action='store_true',
                        help='dual-core lockstep CPU (M0_DCLS); with --fpga also the DCLS_FI hook and DCLS firmware phase')
    args = parser.parse_args()
    if args.dcls and args.reference:
        parser.error('--dcls is not supported with --reference')
    build = Path('build/fpga/reference' if args.reference else 'build/fpga' if args.fpga else 'build/soc')
    if args.irq:
        build = Path('build/soc_irq')
    if args.dcls:
        build = Path('build/dcls') / ('fpga' if args.fpga else 'soc_irq' if args.irq else 'soc')
    output = ROOT / build
    output.mkdir(parents=True, exist_ok=True)
    summary = output / ('rom-summary.json' if args.rom_only else 'summary.json')
    steps = []
    checks = []
    log_path = output / ('rom.log' if args.rom_only else 'trial.log')
    with log_path.open('w', encoding='utf-8') as log:
        def run(name, command, timeout=240):
            print(f'\n--- {name} ---', file=log, flush=True)
            result = subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                    timeout=timeout)
            steps.append(dict(name=name, status='PASS' if result.returncode == 0 else 'FAIL'))
            if result.returncode:
                raise subprocess.CalledProcessError(result.returncode, command)

        status = 'PASS'
        detail = ''
        try:
            run('vendor-manifest', [sys.executable, 'dv/ip/check_manifest.py'])
            manifest = json.loads((ROOT / 'dv/cpu/MANIFEST.json').read_text())
            for name, expected in manifest['files'].items():
                digest = hashlib.sha256((ROOT / 'rtl/cpu' / name).read_bytes()).hexdigest()
                if digest != expected:
                    raise ValueError(f'RV32IMC_S source digest mismatch: {name}')
            elf = build / 'boot.elf'
            binary = build / 'boot.bin'
            obj = build / 'obj'
            defines = ['-DMAGPIE_FPGA'] if args.fpga else []
            if args.dcls and args.fpga:
                defines.append('-DMAGPIE_DCLS')
            vdefs = []
            if args.dcls:
                vdefs = ['+define+M0_DCLS'] + (['+define+DCLS_FI'] if args.fpga else [])
            firmware = ('fpga/reference_fw.S' if args.reference else
                        'dv/soc/fw/irq_nmi.S' if args.irq else 'dv/soc/fw/boot.S')
            run('boot-rom-compile', ['riscv64-unknown-elf-gcc', '-march=rv32imc_zicsr',
                '-mabi=ilp32', '-nostdlib', '-Wl,--no-relax', '-T', 'dv/soc/fw/link.ld',
                *defines, firmware, '-o', elf])
            run('boot-rom-objcopy', ['riscv64-unknown-elf-objcopy', '-O', 'binary',
                elf, binary])
            raw = (ROOT / binary).read_bytes()
            if not raw or len(raw) > 65536:
                raise ValueError(f'invalid ROM length {len(raw)}')
            data = raw + b'\0' * (-len(raw) % 4)
            lines = [f'// Generated from {firmware} by dv/soc/run_trial.py.',
                     'module m0_boot_image(input wire [13:0] word_addr, output reg [31:0] word_data);',
                     '  always @* begin', '    case (word_addr)']
            for offset in range(0, len(data), 4):
                value = int.from_bytes(data[offset:offset + 4], 'little')
                if value:  # 零字由 default 提供（RNMI 向量在 ROM 末端，中間的空隙不展開）
                    lines.append(f"      14'd{offset // 4}: word_data = 32'h{value:08x};")
            lines.extend(["      default: word_data = 32'h00000000;", '    endcase', '  end', 'endmodule'])
            rom_path = output / 'generated/m0_boot_image.v'
            rom_path.parent.mkdir(parents=True, exist_ok=True)
            rom_path.write_text('\n'.join(lines) + '\n')
            if not args.rom_only:
                if args.fpga or args.reference or args.dcls or args.irq:
                    sources = [
                        line for line in (ROOT / 'dv/soc/files.f').read_text().splitlines()
                        if line != 'build/soc/generated/m0_boot_image.v'
                    ]
                    filelist = build / 'files.f'
                    (ROOT / filelist).write_text('\n'.join([*sources, str(rom_path.relative_to(ROOT))]) + '\n')
                    if args.irq:
                        top = 'tb_m0_irq'
                        bench = ['-f', filelist, 'dv/soc/tb_m0_irq.sv']
                        pass_marker = 'PASS IRQ/NMI directed'
                    elif args.dcls and not args.fpga:
                        top = 'tb_m0'
                        bench = ['-f', filelist, 'dv/soc/tb_m0.sv',
                                 'dv/soc/tb_m0_bridge.sv', 'dv/soc/tb_m0_xbar.sv']
                        pass_marker = 'PASS DCLS no-fault'
                    elif args.reference:
                        top = 'tb_fpga_reference_model'
                        bench = ['-f', filelist, 'fpga/reference_driver.sv',
                                 'fpga/m0_pynq_z2_reference_top.sv',
                                 'fpga/tb_fpga_reference_model.sv']
                        pass_marker = 'PASS FPGA reference model'
                    else:
                        top = 'tb_fpga_fw'
                        bench = ['-f', filelist, 'fpga/tb_fpga_fw.sv']
                        pass_marker = 'PASS FPGA DCLS' if args.dcls else 'PASS FPGA ROM'
                else:
                    top = 'tb_m0'
                    bench = ['-f', 'dv/soc/files.f', 'dv/soc/tb_m0.sv',
                             'dv/soc/tb_m0_bridge.sv', 'dv/soc/tb_m0_xbar.sv']
                    pass_marker = 'PASS ROM boot'
                run('verilator-build', ['verilator', '--binary', '--timing', '-Wall', '-Wno-fatal',
                    '--top-module', top, '--Mdir', obj, '-j', '1', '-Idv/soc', *vdefs,
                    'dv/soc/lint_waiver.vlt', *bench])
                run('cold-boot-integration', [obj / f'V{top}'], timeout=60)
                log.flush()
                checks = [line for line in log_path.read_text().splitlines()
                          if line.startswith('PASS ')]
                detail = next((line for line in checks if line.startswith(pass_marker)), '')
                if not detail:
                    raise ValueError('cold-boot test did not emit its PASS marker')
        except (OSError, subprocess.TimeoutExpired) as error:
            status, detail = 'BLOCKED', str(error)
        except (subprocess.CalledProcessError, ValueError) as error:
            status, detail = 'FAIL', str(error)
    result = dict(status=status, top='magpie_m0_top',
                  config='RV32IMC_S (1,1,1)' + (' DCLS DELAY=2' if args.dcls else ''),
                  scope='rom-only' if args.rom_only else 'irq-nmi-directed' if args.irq else 'rtl-trial',
                  steps=steps, checks=checks, detail=detail)
    if args.fpga or args.reference:
        result['board'] = 'pynq_z2'
    summary.write_text(json.dumps(result, indent=2) + '\n')
    print(f'{status} {detail} ({summary})')
    return 0 if status == 'PASS' else 1


if __name__ == '__main__':
    sys.exit(main())
