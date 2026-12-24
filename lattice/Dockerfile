# Open-source ECP5 toolchain for the Ultimate II+L port.
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
        make python3 yosys ghdl nextpnr-ecp5 fpga-trellis fpga-trellis-database gcc-riscv64-unknown-elf \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /work
