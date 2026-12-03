"""Backend interactivo de Questa para el simulador grafico RV32."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
from typing import Callable

from rv32_image import read_hex, write_hex


ROOT = Path(__file__).resolve().parents[2]
IMEM_BYTES = 65536
MAX_HEX_FILE_BYTES = 1024 * 1024
COMMON_SOURCES = tuple(sorted((ROOT / "src" / "common").glob("*.sv")))
CORE_SOURCES = {
    "uniciclo": (
        ROOT / "src" / "uniciclo" / "rv32_single_cycle_control.sv",
        ROOT / "src" / "uniciclo" / "rv32_single_cycle_core.sv",
    ),
    "multiciclo": (ROOT / "src" / "multiciclo" / "rv32_multicycle_core.sv",),
    "pipeline_stall": (
        ROOT / "src" / "segmentado" / "rv32_pipeline_stall_core.sv",
    ),
    "pipeline_forwarding": (
        ROOT / "src" / "segmentado" / "rv32_pipeline_fwd_core.sv",
    ),
}
IMAGES = {
    "rv32_core_test.hex": ROOT / "src" / "tb" / "rv32_core_test.hex",
    "hazards_test.hex": ROOT / "src" / "tb" / "hazards_test.hex",
}
STAGES = {
    "multiciclo": (
        "FETCH",
        "DECODE",
        "EXECUTE",
        "MEMORY_READ",
        "MEMORY_WRITE",
        "WRITEBACK",
        "FP_WRITEBACK",
        "ATOMIC_READ",
        "ATOMIC_WRITE",
        "CSR_WRITE",
    )
}
PIPELINE_STAGES = ("IF", "ID", "EX", "MEM", "WB")


@dataclass(frozen=True)
class PipelineStage:
    name: str
    valid: bool
    pc: int
    instruction: int


class SimulationError(RuntimeError):
    """Error reportado al compilar o iniciar Questa."""


def read_instruction_image(path: str | Path) -> bytes:
    """Load a raw BIN or byte-per-token HEX image that fits the simulated IMEM."""
    image_path = Path(path).expanduser()
    try:
        if not image_path.is_file():
            raise SimulationError(f"No se encontro la imagen: {image_path}")
        file_size = image_path.stat().st_size
        suffix = image_path.suffix.lower()
        if suffix == ".bin":
            if file_size > IMEM_BYTES:
                raise SimulationError(
                    f"La imagen excede la memoria de instrucciones ({IMEM_BYTES} bytes)."
                )
            data = image_path.read_bytes()
        elif suffix == ".hex":
            if file_size > MAX_HEX_FILE_BYTES:
                raise SimulationError(
                    f"El archivo HEX excede el limite de "
                    f"{MAX_HEX_FILE_BYTES} bytes."
                )
            data = read_hex(image_path, max_bytes=IMEM_BYTES)
        else:
            raise SimulationError("La imagen debe tener extension .bin o .hex.")
    except (OSError, ValueError) as error:
        raise SimulationError(f"No se pudo leer la imagen {image_path}: {error}") from error

    if not data:
        raise SimulationError("La imagen de instrucciones esta vacia.")
    if len(data) % 2:
        raise SimulationError(
            "La imagen debe tener un numero par de bytes para instrucciones RV32C."
        )
    return data


@dataclass(frozen=True)
class CoreSnapshot:
    pc: int
    instruction_pc: int
    instruction: int
    fetch_instruction: int
    stage: str
    retired: int
    halted: bool
    trap: bool
    registers: tuple[int, ...]
    floating_registers: tuple[int, ...]
    memory: tuple[int, ...]
    pipeline_stages: tuple[PipelineStage, ...] = ()
    hazard_active: bool = False
    stall_active: bool = False
    flush_active: bool = False
    forwarding: tuple[int, int] = (0, 0)
    pipeline_model: bool = False


@dataclass(frozen=True)
class SimulationSnapshot:
    cycle: int
    time_ns: int
    cores: tuple[CoreSnapshot, CoreSnapshot]


def _instance_source(model: str, index: int, image_name: str) -> str:
    instance = f"processor_{index}"
    signals = (
        f"logic halted_{index}, trap_{index};\n"
        f"logic [31:0] trap_pc_{index}, pc_debug_{index};\n"
        f"logic [63:0] retired_count_{index};\n"
    )
    if model.startswith("pipeline_"):
        signals += (
            f"logic [31:0] if_pc_{index}, id_pc_{index}, ex_pc_{index}, "
            f"mem_pc_{index}, wb_pc_{index};\n"
            f"logic [31:0] if_instr_{index}, id_instr_{index}, ex_instr_{index}, "
            f"mem_instr_{index}, wb_instr_{index};\n"
            f"logic [4:0] stage_valid_{index};\n"
            f"logic stall_{index}, flush_{index};\n"
            f"logic [1:0] forward_a_{index}, forward_b_{index};\n"
        )
    module = (
        "rv32_single_cycle_core"
        if model == "uniciclo"
        else "rv32_multicycle_core"
    )
    if model.startswith("pipeline_"):
        module = (
            "rv32_pipeline_stall_core"
            if model == "pipeline_stall"
            else "rv32_pipeline_fwd_core"
        )
        forward_ports = (
            f".forward_a_out(forward_a_{index}), .forward_b_out(forward_b_{index}),\n"
            if model == "pipeline_forwarding"
            else ""
        )
        return signals + f"""\
{module} #(
    .IMEM_BYTES({IMEM_BYTES}),
    .DMEM_BYTES(256),
    .IMEM_INIT_FILE("src/tb/{image_name}"),
    .IMEM_INIT_FORMAT("HEX")
) processor_{index} (
    .clk(clk), .reset(reset),
    .halted(halted_{index}), .trap(trap_{index}),
    .trap_pc(trap_pc_{index}), .pc_debug(pc_debug_{index}),
    .retired_count(retired_count_{index}),
    .if_pc_out(if_pc_{index}), .id_pc_out(id_pc_{index}),
    .ex_pc_out(ex_pc_{index}), .mem_pc_out(mem_pc_{index}), .wb_pc_out(wb_pc_{index}),
    .if_instr_out(if_instr_{index}), .id_instr_out(id_instr_{index}),
    .ex_instr_out(ex_instr_{index}), .mem_instr_out(mem_instr_{index}),
    .wb_instr_out(wb_instr_{index}), .stage_valid_out(stage_valid_{index}),
    .stall_active(stall_{index}), .flush_active(flush_{index}),
    {forward_ports}.active_imem(), .active_decoder(), .active_regfile(),
    .active_alu(), .active_fpu(), .active_dmem()
);
"""
    return signals + f"""\
{module} #(
    .IMEM_BYTES({IMEM_BYTES}),
    .DMEM_BYTES(256),
    .IMEM_INIT_FILE("src/tb/{image_name}"),
    .IMEM_INIT_FORMAT("HEX")
) {instance} (
    .clk(clk),
    .reset(reset),
    .halted(halted_{index}),
    .trap(trap_{index}),
    .trap_pc(trap_pc_{index}),
    .pc_debug(pc_debug_{index}),
    .retired_count(retired_count_{index})
);
"""


def _core_report(model: str, index: int) -> str:
    instance = f"processor_{index}"
    if model.startswith("pipeline_"):
        instruction_pc = f"if_pc_{index}"
        instruction = f"if_instr_{index}"
        stage = "0"
    elif model == "uniciclo":
        instruction_pc = f"pc_debug_{index}"
        instruction = f"{instance}.instruction"
        stage = "0"
    else:
        instruction_pc = f"{instance}.instruction_pc"
        instruction = f"{instance}.instruction_register"
        stage = f"{instance}.state"

    lines = [
        (
            f'        $fwrite(report_fd, "CORE|{index}|%08h|%08h|%08h|%08h|'
            '%0d|%0d|%0d|%0d\\n", '
            f"pc_debug_{index}, {instruction_pc}, {instruction}, "
            f"{instance}.instruction_word, {stage}, retired_count_{index}, "
            f"halted_{index}, trap_{index});"
        )
    ]
    if model.startswith("pipeline_"):
        hazard_signal = (
            f"({instance}.data_hazard_stall || {instance}.csr_fp_hazard)"
            if model == "pipeline_stall"
            else f"({instance}.load_use_stall || {instance}.csr_fp_hazard)"
        )
        lines.append(
            f'        $fwrite(report_fd, "PIPE|{index}|%0d|%0d|%0d|%0d|%0d\\n", '
            f"stall_{index}, {hazard_signal}, flush_{index}, "
            f"forward_a_{index}, forward_b_{index});"
        )
        for stage_index, stage_name in enumerate(PIPELINE_STAGES):
            name = stage_name.lower()
            lines.append(
                f'        $fwrite(report_fd, "STAGE|{index}|{stage_name}|%0d|%08h|%08h\\n", '
                f"stage_valid_{index}[{stage_index}], {name}_pc_{index}, "
                f"{name}_instr_{index});"
            )
    else:
        lines.append(
            f'        $fwrite(report_fd, "PIPE|{index}|0|0|0|0|0\\n");'
        )
    for register in range(32):
        value = (
            "32'b0"
            if register == 0
            else f"{instance}.integer_registers.registers[{register}]"
        )
        lines.append(
            f'        $fwrite(report_fd, "REG|{index}|{register}|%08h\\n", {value});'
        )
    for register in range(32):
        value = f"{instance}.floating_registers.registers[{register}]"
        lines.append(
            f'        $fwrite(report_fd, "FREG|{index}|{register}|%016h\\n", {value});'
        )
    for address in range(256):
        lines.append(
            f'        $fwrite(report_fd, "MEM|{index}|{address}|%02h\\n", '
            f"{instance}.memory.data_memory[{address}]);"
        )
    return "\n".join(lines)


def _interactive_testbench(
    model_keys: tuple[str, str], image_name: str
) -> str:
    instances = "\n".join(
        _instance_source(model, index, image_name)
        for index, model in enumerate(model_keys, start=1)
    )
    reports = "\n".join(
        _core_report(model, index)
        for index, model in enumerate(model_keys, start=1)
    )
    return f"""\
`timescale 1ns/1ps
module tb_gui_interactive;
    logic clk = 1'b0;
    logic reset = 1'b1;
    integer cycle_count = 0;
    integer report_fd;
    integer ready_fd;
    integer command_fd;
    integer scan_result;
    integer command_id;
    integer requested_steps;
    integer last_command_id = 0;
    integer step_index;
    string command_path;
{instances}
    task automatic write_snapshot(input integer snapshot_id);
    begin
        report_fd = $fopen("snapshot.tmp", "w");
        if (report_fd == 0) $fatal(1, "No se pudo crear snapshot.tmp");
        $fwrite(report_fd, "META|%0d|%0d|%0d\\n",
                snapshot_id, cycle_count, cycle_count * 10);
{reports}
        $fclose(report_fd);
        ready_fd = $fopen("snapshot.ready", "w");
        if (ready_fd == 0) $fatal(1, "No se pudo crear snapshot.ready");
        $fwrite(ready_fd, "%0d\\n", snapshot_id);
        $fclose(ready_fd);
    end
    endtask

    initial begin
        #5 clk = 1'b1;
        #5 clk = 1'b0;
        #5 clk = 1'b1;
        #5 clk = 1'b0;
        reset = 1'b0;
        write_snapshot(0);
        forever begin
            #1000;
            command_path = $sformatf("command_%0d.txt", last_command_id + 1);
            command_fd = $fopen(command_path, "r");
            if (command_fd != 0) begin
                scan_result = $fscanf(command_fd, "%d %d",
                                      command_id, requested_steps);
                $fclose(command_fd);
                if ((scan_result == 2) && (command_id > last_command_id)) begin
                    last_command_id = command_id;
                    if (requested_steps == 0) begin
                        $finish;
                    end else begin
                        for (step_index = 0; step_index < requested_steps; step_index++) begin
                            if (!(halted_1 && halted_2)) begin
                                clk = 1'b1;
                                #5;
                                cycle_count = cycle_count + 1;
                                clk = 1'b0;
                                #5;
                            end
                        end
                        write_snapshot(command_id);
                    end
                end
            end
        end
    end
endmodule
"""


def _compile(command: list[str], cwd: Path, phase: str) -> None:
    result = subprocess.run(
        command,
        cwd=cwd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )
    if result.returncode:
        details = (result.stdout + result.stderr).strip()
        raise SimulationError(
            f"{phase} termino con codigo {result.returncode}.\n{details[-5000:]}"
        )


def _read_snapshot(
    path: Path, model_keys: tuple[str, str]
) -> SimulationSnapshot:
    def parse_logic(value: str, base: int = 10) -> int:
        normalized = value.translate(
            str.maketrans({"x": "0", "X": "0", "z": "0", "Z": "0", "?": "0"})
        )
        return int(normalized, base)

    try:
        lines = path.read_text(encoding="ascii").splitlines()
    except OSError as error:
        raise SimulationError(f"No se pudo leer el estado de simulacion: {error}") from error

    metadata: tuple[int, int] | None = None
    core_rows: dict[int, tuple[int, ...]] = {}
    pipe_rows: dict[int, tuple[bool, bool, bool, int, int]] = {}
    stage_rows: dict[int, list[PipelineStage]] = {1: [], 2: []}
    registers: dict[int, list[int]] = {1: [0] * 32, 2: [0] * 32}
    floating_registers: dict[int, list[int]] = {1: [0] * 32, 2: [0] * 32}
    memory: dict[int, list[int]] = {1: [0] * 256, 2: [0] * 256}
    try:
        for line in lines:
            parts = line.split("|")
            if parts[0] == "META":
                metadata = (int(parts[2]), int(parts[3]))
            elif parts[0] == "CORE":
                core_rows[int(parts[1])] = tuple(
                    parse_logic(value, 16) if i < 4 else parse_logic(value)
                    for i, value in enumerate(parts[2:])
                )
            elif parts[0] == "PIPE":
                pipe_rows[int(parts[1])] = (
                    bool(parse_logic(parts[2])),
                    bool(parse_logic(parts[3])),
                    bool(parse_logic(parts[4])),
                    parse_logic(parts[5]),
                    parse_logic(parts[6]),
                )
            elif parts[0] == "STAGE":
                stage_rows[int(parts[1])].append(
                    PipelineStage(
                        name=parts[2],
                        valid=bool(parse_logic(parts[3])),
                        pc=parse_logic(parts[4], 16),
                        instruction=parse_logic(parts[5], 16),
                    )
                )
            elif parts[0] == "REG":
                registers[int(parts[1])][int(parts[2])] = parse_logic(parts[3], 16)
            elif parts[0] == "FREG":
                floating_registers[int(parts[1])][int(parts[2])] = parse_logic(parts[3], 16)
            elif parts[0] == "MEM":
                memory[int(parts[1])][int(parts[2])] = parse_logic(parts[3], 16)
    except (IndexError, ValueError) as error:
        raise SimulationError(f"El estado de simulacion esta incompleto: {error}") from error

    if (
        metadata is None
        or set(core_rows) != {1, 2}
        or set(pipe_rows) != {1, 2}
    ):
        raise SimulationError("El estado de simulacion no contiene los dos procesadores.")
    cycle, time_ns = metadata
    cores = []
    for index, model in enumerate(model_keys, start=1):
        row = core_rows[index]
        if len(row) != 8:
            raise SimulationError(f"El procesador {index} devolvio un estado incompleto.")
        stage_code = row[4]
        is_pipeline = model.startswith("pipeline_")
        if is_pipeline:
            stage = "Pipeline"
        elif model == "multiciclo":
            stage_names = STAGES["multiciclo"]
            stage = (
                stage_names[stage_code]
                if stage_code < len(stage_names)
                else f"STATE_{stage_code}"
            )
        else:
            stage = "Ciclo unico"
        cores.append(
            CoreSnapshot(
                pc=row[0],
                instruction_pc=row[1],
                instruction=row[2],
                fetch_instruction=row[3],
                stage=stage,
                retired=row[5],
                halted=bool(row[6]),
                trap=bool(row[7]),
                registers=tuple(registers[index]),
                floating_registers=tuple(floating_registers[index]),
                memory=tuple(memory[index]),
                pipeline_stages=tuple(stage_rows[index]),
                stall_active=pipe_rows[index][0],
                hazard_active=pipe_rows[index][1],
                flush_active=pipe_rows[index][2],
                forwarding=(pipe_rows[index][3], pipe_rows[index][4]),
                pipeline_model=is_pipeline,
            )
        )
    return SimulationSnapshot(cycle, time_ns, (cores[0], cores[1]))


def run_interactive_session(
    model_keys: tuple[str, str],
    image_name: str,
    tools: dict[str, str],
    requests: queue.Queue[int],
    stop_event: threading.Event,
    emit: Callable[[str, object], None],
) -> None:
    """Compile una sesion Questa y procesa solicitudes de ciclos interactivos."""
    for model in model_keys:
        if model not in CORE_SOURCES:
            raise SimulationError(f"Modelo no disponible: {model}")
    image_path = IMAGES.get(image_name, Path(image_name))
    image_data = read_instruction_image(image_path)

    with tempfile.TemporaryDirectory(prefix="rv32_gui_") as temp_name:
        cwd = Path(temp_name)
        image_target = cwd / "src" / "tb" / "rv32_gui_program.hex"
        image_target.parent.mkdir(parents=True, exist_ok=True)
        write_hex(image_target, image_data)
        testbench = cwd / "tb_gui_interactive.sv"
        testbench.write_text(
            _interactive_testbench(model_keys, image_target.name), encoding="ascii"
        )

        emit("status", "Creando biblioteca Questa...")
        _compile([tools["vlib"], "work"], cwd, "vlib")
        core_sources = tuple(
            dict.fromkeys(path for model in model_keys for path in CORE_SOURCES[model])
        )
        sources = [
            *COMMON_SOURCES,
            ROOT / "src" / "ALU" / "alu.sv",
            *core_sources,
            testbench,
        ]
        emit("status", "Compilando los dos procesadores...")
        _compile(
            [tools["vlog"], "-sv", "-work", "work", *(str(path) for path in sources)],
            cwd,
            "vlog",
        )

        emit("status", "Iniciando simulacion...")
        process = subprocess.Popen(
            [
                tools["vsim"],
                "-c",
                "-lib",
                "work",
                "tb_gui_interactive",
                "-do",
                "run -all",
            ],
            cwd=cwd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.STDOUT,
        )
        command_id = 0
        try:
            ready_path = cwd / "snapshot.ready"
            snapshot_path = cwd / "snapshot.tmp"
            if not _wait_for_snapshot(
                process, stop_event, ready_path, snapshot_path, 0
            ):
                return
            emit("ready", _read_snapshot(snapshot_path, model_keys))

            while not stop_event.is_set():
                if process.poll() is not None:
                    raise SimulationError(
                        f"Questa termino inesperadamente (codigo {process.returncode})."
                    )
                try:
                    steps = requests.get(timeout=0.1)
                except queue.Empty:
                    continue
                if steps < 1:
                    continue

                command_id += 1
                command_path = cwd / f"command_{command_id}.txt"
                command_path.write_text(
                    f"{command_id} {steps}\n", encoding="ascii"
                )
                if not _wait_for_snapshot(
                    process,
                    stop_event,
                    ready_path,
                    snapshot_path,
                    command_id,
                ):
                    return
                snapshot = _read_snapshot(snapshot_path, model_keys)
                emit("snapshot", snapshot)
                if all(core.halted for core in snapshot.cores):
                    return
        finally:
            if process.poll() is None:
                try:
                    shutdown_id = command_id + 1
                    shutdown_path = cwd / f"command_{shutdown_id}.txt"
                    shutdown_path.write_text(
                        f"{shutdown_id} 0\n", encoding="ascii"
                    )
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
                except OSError:
                    process.kill()
                    process.wait()


def _wait_for_snapshot(
    process: subprocess.Popen[str],
    stop_event: threading.Event,
    ready_path: Path,
    snapshot_path: Path,
    expected_id: int,
) -> bool:
    while not stop_event.is_set():
        if process.poll() is not None:
            raise SimulationError("Questa termino antes de producir el estado solicitado.")
        try:
            ready_id = int(ready_path.read_text(encoding="ascii").strip())
        except (OSError, ValueError):
            stop_event.wait(0.02)
            continue
        if ready_id == expected_id and snapshot_path.exists():
            return True
        stop_event.wait(0.02)
    return False
