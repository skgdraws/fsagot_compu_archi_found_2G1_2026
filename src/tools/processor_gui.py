#!/usr/bin/env python3
"""Interfaz Tkinter para observar y ejecutar dos nucleos RV32."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
import queue
import shutil
import threading
import tkinter as tk
from tkinter import filedialog, messagebox, scrolledtext, ttk
from typing import Callable

from rv32_gui_sim import (
    CoreSnapshot,
    IMAGE,
    PIPELINE_MODELS,
    ROOT,
    SimulationError,
    SimulationSnapshot,
    run_interactive_session,
)


MODEL_CHOICES = (
    ("uniciclo", "Uniciclo", True),
    ("multiciclo", "Multiciclo", True),
    ("pipeline", "Pipeline (Forwarding)", True),
    ("pipeline_stall", "Pipeline (Stalls)", True),
)
MODEL_LABELS = {choice[0]: choice[1] for choice in MODEL_CHOICES}

# Latencia realista por ciclo (ns) segun camino critico de hardware:
# - Uniciclo: PC + IMEM + RegFile + ImmGen + ALU/FPU + DMEM + WB (~28 ns)
# - Multiciclo: etapa mas lenta (memoria/ALU) + registro inter-estado (~8 ns)
# - Pipeline (Stalls): etapa mas lenta + registros de pipeline (~7 ns)
# - Pipeline (Forwarding): etapa mas lenta + muxes/comparadores de bypass (~8.5 ns)
MODEL_CYCLE_NS: dict[str, float] = {
    "uniciclo": 28.0,
    "multiciclo": 8.0,
    "pipeline_stall": 7.0,
    "pipeline": 8.5,
}

EXECUTION_MODES = ("Paso a paso", "Ritmo configurable", "Ejecucion completa")
FORWARD_LABELS = {
    0: "Ninguno (00)",
    1: "Desde EX/MEM (01)",
    2: "Desde MEM/WB (10)",
}


def _format_ns(value: float) -> str:
    return f"{value:.1f}" if value % 1 else f"{int(value)}"


@dataclass(frozen=True)
class ProcessorMetrics:
    model: str
    cycles: int
    time_ns: str
    retired: int
    cpi: str
    stalls: int
    flushes: int


@dataclass(frozen=True)
class RunRecord:
    run: int
    started: str
    image: str
    result: str
    processors: tuple[ProcessorMetrics, ProcessorMetrics]


def _available_images() -> list[str]:
    tb_dir = ROOT / "src" / "tb"
    images = sorted(path.name for path in tb_dir.glob("*.hex"))
    if IMAGE.name not in images:
        images.insert(0, IMAGE.name)
    return images


class HardwareDiagramCanvas(tk.Canvas):
    """Diagrama grafico de bloques fisicos que resalta modulos activos por ciclo."""

    def __init__(self, parent: ttk.Frame, **kwargs: object) -> None:
        kwargs.setdefault("height", 215)
        kwargs.setdefault("bg", "#f8fafc")
        kwargs.setdefault("highlightthickness", 1)
        kwargs.setdefault("highlightbackground", "#cbd5e1")
        super().__init__(parent, **kwargs)
        self.bind("<Configure>", lambda _event: self.redraw())
        self._state: tuple[CoreSnapshot, str] | None = None

    def update_core(self, core: CoreSnapshot, model: str) -> None:
        self._state = (core, model)
        self.redraw()

    def redraw(self) -> None:
        self.delete("all")
        width = max(self.winfo_width(), 260)
        height = max(self.winfo_height(), 215)
        compact = width < 420

        if self._state is None:
            self.create_text(
                width // 2,
                height // 2,
                text="Inicie una simulacion para visualizar los modulos de hardware",
                fill="#64748b",
                font=("Segoe UI", 8 if compact else 9),
                width=width - 20,
                justify="center",
            )
            return

        core, model = self._state
        is_pipeline = core.pipeline is not None
        is_multicycle = model == "multiciclo"
        has_fwd = model == "pipeline"

        active_imem = False
        active_decoder = False
        active_regfile = False
        active_alu = False
        active_fpu = False
        active_dmem = False
        stall = False
        flush = False
        fwd_a = 0
        fwd_b = 0

        if core.pipeline is not None:
            pipe = core.pipeline
            active_imem = bool(pipe.active_imem)
            active_decoder = bool(pipe.active_decoder)
            active_regfile = bool(pipe.active_regfile)
            active_alu = bool(pipe.active_alu)
            active_fpu = bool(pipe.active_fpu)
            active_dmem = bool(pipe.active_dmem)
            stall = bool(pipe.stall_active)
            flush = bool(pipe.flush_active)
            fwd_a = int(pipe.forward_a)
            fwd_b = int(pipe.forward_b)
        elif not core.halted:
            stage_upper = core.stage.upper()
            if model == "uniciclo":
                opcode = core.instruction & 0x7F
                is_compressed = (core.instruction & 0x3) != 0x3
                active_imem = True
                active_decoder = True
                active_regfile = True
                active_alu = True
                # FPU activa en opcodes RV32F/D (LOAD-FP 0x07, STORE-FP 0x27, MADD..OP-FP 0x43..0x53)
                active_fpu = (not is_compressed) and opcode in (
                    0x07,
                    0x27,
                    0x43,
                    0x47,
                    0x4B,
                    0x4F,
                    0x53,
                )
                # DMEM activa solo en LOAD (0x03), LOAD-FP (0x07), STORE (0x23), STORE-FP (0x27), AMO (0x2F)
                active_dmem = (not is_compressed) and opcode in (
                    0x03,
                    0x07,
                    0x23,
                    0x27,
                    0x2F,
                )
                # Branch Unit activa en BRANCH (0x63), JALR (0x67), JAL (0x6F)
                flush = (not is_compressed) and opcode in (0x63, 0x67, 0x6F)
            else:
                active_imem = "FETCH" in stage_upper
                active_decoder = "DECODE" in stage_upper
                active_regfile = "DECODE" in stage_upper or "WB" in stage_upper
                active_alu = (
                    "EXEC" in stage_upper
                    or "FETCH" in stage_upper
                    or "MEM" in stage_upper
                )
                active_fpu = "EXEC" in stage_upper
                active_dmem = "MEM" in stage_upper

        titles = {
            "uniciclo": f"Datapath Uniciclo ({_format_ns(MODEL_CYCLE_NS['uniciclo'])} ns/ciclo)",
            "multiciclo": f"Datapath Multiciclo: {core.stage} ({_format_ns(MODEL_CYCLE_NS['multiciclo'])} ns)",
            "pipeline_stall": f"Pipeline Stalls ({_format_ns(MODEL_CYCLE_NS['pipeline_stall'])} ns)",
            "pipeline": f"Pipeline Forwarding ({_format_ns(MODEL_CYCLE_NS['pipeline'])} ns)",
        }
        self.create_text(
            8,
            11,
            anchor="w",
            text=titles.get(model, MODEL_LABELS.get(model, model)),
            fill="#0f172a",
            font=("Segoe UI", 8 if compact else 9, "bold"),
        )

        # Leyenda de estados
        legend = [("#bbf7d0", "#166534", "Activo"), ("#f1f5f9", "#94a3b8", "Inactivo")]
        if is_pipeline or model == "uniciclo":
            legend.append(("#fed7aa", "#c2410c", "Hazard/Jump"))
        if has_fwd:
            legend.append(("#bae6fd", "#0369a1", "Fwd"))

        legend_y = 25 if compact else 11
        lx = width - 8
        for fill_c, out_c, lbl in reversed(legend):
            lx -= len(lbl) * 6 + 15
            self.create_rectangle(
                lx,
                legend_y - 5,
                lx + 9,
                legend_y + 4,
                fill=fill_c,
                outline=out_c,
                width=1.2,
            )
            self.create_text(
                lx + 12,
                legend_y,
                anchor="w",
                text=lbl,
                fill="#334155",
                font=("Segoe UI", 7),
            )

        def draw_block(
            x1: float, y1: float, x2: float, y2: float, title: str, sub: str, status: str
        ) -> None:
            palette = {
                "active": ("#bbf7d0", "#166534", "#14532d"),
                "hazard": ("#fed7aa", "#c2410c", "#7c2d12"),
                "fwd": ("#bae6fd", "#0369a1", "#0c4a6e"),
                "reg": ("#e2e8f0", "#475569", "#1e293b"),
                "inactive": ("#f1f5f9", "#94a3b8", "#64748b"),
            }
            bg_c, border_c, txt_c = palette.get(status, palette["inactive"])
            lw = 1.8 if status not in ("inactive", "reg") else 1.0
            self.create_rectangle(x1, y1, x2, y2, fill=bg_c, outline=border_c, width=lw)
            cy = (y1 + y2) / 2 - (5 if sub else 0)
            self.create_text(
                (x1 + x2) / 2,
                cy,
                text=title,
                fill=txt_c,
                font=("Segoe UI", 7 if compact else 8, "bold"),
            )
            if sub:
                self.create_text(
                    (x1 + x2) / 2,
                    cy + 11,
                    text=sub,
                    fill=txt_c,
                    font=("Segoe UI", 6 if compact else 7),
                )

        # 6 columnas: PC | IMEM | Decoder | ALU/FPU | DMEM | RegFile WB
        margin_x = 6
        col_w = (width - 2 * margin_x) / 6.0
        pad_x = 2 if compact else 4
        top_y = 36 if compact else 27
        box_h = 52 if compact else 58

        if core.halted:
            pc_status = "inactive"
            pc_sub = "HALT"
        elif stall:
            pc_status = "hazard"
            pc_sub = "HOLD"
        elif flush:
            pc_status = "hazard"
            pc_sub = "JUMP"
        elif active_imem:
            pc_status = "active"
            pc_sub = "PC+4"
        else:
            pc_status = "inactive"
            pc_sub = "WAIT"

        exec_sub = (
            "FPU"
            if (active_fpu and not active_alu)
            else (
                "ALU+FPU"
                if (active_alu and active_fpu)
                else ("EX" if compact else "Execute")
            )
        )

        stages = (
            ("PC", pc_sub, pc_status),
            ("IMEM", "IF" if compact else "Fetch", "active" if active_imem else "inactive"),
            (
                "Dec" if compact else "Decoder",
                "ID" if compact else "Control",
                "active" if active_decoder else "inactive",
            ),
            (
                "ALU/FPU" if compact else "ALU / FPU",
                exec_sub,
                "active" if (active_alu or active_fpu) else "inactive",
            ),
            ("DMEM", "MEM" if compact else "Memory", "active" if active_dmem else "inactive"),
            (
                "RegWB" if compact else "RegFile WB",
                "WB" if compact else "WriteBack",
                "active" if active_regfile else "inactive",
            ),
        )

        coords: list[tuple[float, float, float, float, float]] = []
        for idx, (name, sub, st) in enumerate(stages):
            x1 = margin_x + idx * col_w + pad_x
            x2 = margin_x + (idx + 1) * col_w - pad_x
            y1 = top_y
            y2 = top_y + box_h
            draw_block(x1, y1, x2, y2, name, sub, st)
            coords.append(((x1 + x2) / 2, y1, y2, x1, x2))

            if idx < 5:
                nx1 = margin_x + (idx + 1) * col_w + pad_x
                mid_y = (y1 + y2) / 2
                self.create_line(
                    x2, mid_y, nx1, mid_y, arrow=tk.LAST, fill="#475569", width=1.1
                )
                if is_pipeline and idx >= 1:
                    rx = (x2 + nx1) / 2
                    reg_labels = ("IF/ID", "ID/EX", "EX/MEM", "MEM/WB")
                    self.create_rectangle(
                        rx - 2,
                        y1 - 2,
                        rx + 2,
                        y2 + 2,
                        fill="#cbd5e1",
                        outline="#475569",
                    )
                    if not compact:
                        self.create_text(
                            rx,
                            y2 + 9,
                            text=reg_labels[idx - 1],
                            fill="#475569",
                            font=("Segoe UI", 6),
                        )

        bot_y1 = top_y + box_h + (15 if compact else 20)
        bot_y2 = bot_y1 + (44 if compact else 48)

        # Fila inferior: bloques auxiliares segun arquitectura
        if is_multicycle:
            stage_u = core.stage.upper()
            draw_block(
                coords[1][3],
                bot_y1,
                coords[1][4],
                bot_y2,
                "IR",
                "Instr Reg",
                "active" if ("FETCH" in stage_u or "DECODE" in stage_u) else "reg",
            )
            draw_block(
                coords[2][3],
                bot_y1,
                coords[2][4],
                bot_y2,
                "ImmGen / AB",
                "Regs A, B",
                "active" if "DECODE" in stage_u else "reg",
            )
            draw_block(
                coords[3][3],
                bot_y1,
                coords[3][4],
                bot_y2,
                "ALUOut",
                "Reg EX",
                "active" if "EXEC" in stage_u else "reg",
            )
            draw_block(
                coords[4][3],
                bot_y1,
                coords[4][4],
                bot_y2,
                "MDR",
                "Mem Data",
                "active" if ("MEM" in stage_u or "WB" in stage_u) else "reg",
            )
        else:
            # ImmGen + RegFile lectura bajo Decoder (etapa ID)
            draw_block(
                coords[2][3],
                bot_y1,
                coords[2][4],
                bot_y2,
                "ImmGen/RF" if compact else "ImmGen + RF",
                "rs1/rs2/imm",
                "active" if (active_decoder or active_regfile) else "inactive",
            )

            # Branch / Jump Unit bajo ALU (etapa EX)
            br_status = "hazard" if flush else "inactive"
            br_sub = "JUMP" if flush else ("PC+Imm" if not compact else "Br")
            draw_block(
                coords[3][3],
                bot_y1,
                coords[3][4],
                bot_y2,
                "Branch" if compact else "Branch Unit",
                br_sub,
                br_status,
            )
            if flush:
                self.create_line(
                    coords[3][0],
                    bot_y2,
                    coords[3][0],
                    bot_y2 + 8,
                    coords[0][0],
                    bot_y2 + 8,
                    coords[0][0],
                    coords[0][2],
                    arrow=tk.LAST,
                    fill="#c2410c",
                    width=1.6,
                    dash=(3, 2),
                )

            if is_pipeline:
                hz_status = "hazard" if (stall or flush) else "inactive"
                hz_sub = "STALL" if stall else ("FLUSH" if flush else "OK")
                draw_block(
                    coords[0][3],
                    bot_y1,
                    coords[1][4],
                    bot_y2,
                    "Hazard Unit",
                    hz_sub,
                    hz_status,
                )

                if has_fwd:
                    fwd_active = (fwd_a != 0) or (fwd_b != 0)
                    fw_sub = f"A:{fwd_a:02b} B:{fwd_b:02b}" if fwd_active else "Bypass: 00"
                    fw_x1 = coords[4][3]
                    fw_x2 = coords[5][4]
                    draw_block(
                        fw_x1,
                        bot_y1,
                        fw_x2,
                        bot_y2,
                        "Fwd Unit" if compact else "Forwarding Unit",
                        fw_sub,
                        "fwd" if fwd_active else "inactive",
                    )
                    if fwd_active:
                        self.create_line(
                            (fw_x1 + fw_x2) / 2,
                            bot_y1,
                            coords[3][0],
                            coords[3][2],
                            arrow=tk.LAST,
                            fill="#0284c7",
                            width=1.8,
                            dash=(4, 2),
                        )


class ProcessorPanel:
    def __init__(
        self,
        parent: ttk.Frame,
        title: str,
        initial_model: str,
        on_model_change: Callable[[], None],
    ) -> None:
        self.frame = ttk.LabelFrame(parent, text=title, padding=8)
        self.on_model_change = on_model_change
        self.model = tk.StringVar(value=initial_model)
        self.status = tk.StringVar(value="Esperando simulacion")
        self.summary = tk.StringVar(value="Ciclo: --    Tiempo simulado: -- ns")
        self.pc = tk.StringVar(value="PC: --")
        self.instruction = tk.StringVar(value="Instruccion: --")
        self.stage = tk.StringVar(value="Estado: --")
        self.retired = tk.StringVar(value="Retiradas: --")
        self.trap = tk.StringVar(value="Trap: --")
        self.image_info = tk.StringVar(
            value=f"Imagen de instrucciones: {IMAGE.name}"
        )

        model_row = ttk.Frame(self.frame)
        model_row.grid(row=0, column=0, sticky="ew")
        ttk.Label(model_row, text="Modelo:").pack(side="left")
        self.selected_label = tk.StringVar(value=MODEL_LABELS[initial_model])
        self.selector = ttk.Menubutton(model_row, textvariable=self.selected_label)
        self.menu = tk.Menu(self.selector, tearoff=False)
        for key, label, enabled in MODEL_CHOICES:
            self.menu.add_radiobutton(
                label=label,
                variable=self.model,
                value=key,
                state="normal" if enabled else "disabled",
                command=self._update_model_label,
            )
        self.selector["menu"] = self.menu
        self.selector.pack(side="left", padx=(6, 0))

        ttk.Label(self.frame, textvariable=self.status).grid(
            row=1, column=0, sticky="w", pady=(4, 0)
        )
        ttk.Label(
            self.frame, textvariable=self.summary, font=("Segoe UI", 9, "bold")
        ).grid(row=2, column=0, sticky="w", pady=(4, 4))

        self.tabs = ttk.Notebook(self.frame)
        self.tabs.grid(row=3, column=0, sticky="nsew")
        state_tab = ttk.Frame(self.tabs, padding=6)
        registers_tab = ttk.Frame(self.tabs, padding=6)
        memory_tab = ttk.Frame(self.tabs, padding=6)
        pipeline_tab = ttk.Frame(self.tabs, padding=6)
        diagram_tab = ttk.Frame(self.tabs, padding=4)
        self.tabs.add(state_tab, text="Estado")
        self.tabs.add(registers_tab, text="Registros")
        self.tabs.add(memory_tab, text="Memoria")
        self.tabs.add(pipeline_tab, text="Pipeline")
        self.tabs.add(diagram_tab, text="Diagrama HW")

        for row, variable in enumerate(
            (self.pc, self.instruction, self.stage, self.retired, self.trap)
        ):
            ttk.Label(
                state_tab, textvariable=variable, font=("Consolas", 9)
            ).grid(row=row, column=0, sticky="w", pady=2)
        ttk.Label(
            state_tab,
            textvariable=self.image_info,
            font=("Consolas", 9),
            wraplength=320,
        ).grid(row=5, column=0, sticky="w", pady=(8, 0))

        self.registers = self._text_view(registers_tab)
        self.memory = self._text_view(memory_tab)
        self.pipeline = self._text_view(pipeline_tab)
        self.hw_diagram = HardwareDiagramCanvas(diagram_tab)
        self.hw_diagram.pack(fill="both", expand=True)

        self.frame.columnconfigure(0, weight=1)
        self.frame.rowconfigure(3, weight=1)
        self.frame.bind("<Configure>", self._update_wraplength)

    @staticmethod
    def _text_view(parent: ttk.Frame) -> scrolledtext.ScrolledText:
        view = scrolledtext.ScrolledText(
            parent,
            height=11,
            width=40,
            wrap="none",
            state="disabled",
            font=("Consolas", 9),
        )
        view.pack(fill="both", expand=True)
        return view

    def _update_model_label(self) -> None:
        self.selected_label.set(MODEL_LABELS[self.model.get()])
        self.on_model_change()

    def _update_wraplength(self, event: tk.Event) -> None:
        for child in self.tabs.winfo_children():
            for label in child.winfo_children():
                if isinstance(label, ttk.Label):
                    label.configure(wraplength=max(180, event.width - 28))

    @staticmethod
    def _replace_text(view: scrolledtext.ScrolledText, value: str) -> None:
        view.configure(state="normal")
        view.delete("1.0", "end")
        view.insert("1.0", value)
        view.configure(state="disabled")

    def update_snapshot(
        self,
        snapshot: SimulationSnapshot,
        core: CoreSnapshot,
        model: str,
        slot: int,
        image_name: str,
        core_cycles: int,
    ) -> None:
        cycle_ns = MODEL_CYCLE_NS.get(model, 10.0)
        sim_time_str = _format_ns(core_cycles * cycle_ns)
        self.image_info.set(f"Imagen de instrucciones: {image_name}")
        self.summary.set(
            f"Ciclo: {core_cycles} ({_format_ns(cycle_ns)} ns/ciclo)   "
            f"Tiempo: {sim_time_str} ns"
        )
        self.pc.set(f"PC de fetch: 0x{core.pc:08X}")
        self.instruction.set(f"Instruccion activa: 0x{core.instruction:08X}")
        self.stage.set(f"Estado: {core.stage}")
        self.retired.set(f"Instrucciones retiradas: {core.retired}")
        self.trap.set(
            f"Detenido: {'si' if core.halted else 'no'}    "
            f"Trap: {'si' if core.trap else 'no'}"
        )
        self.status.set("Procesador detenido" if core.halted else "En ejecucion")
        self.hw_diagram.update_core(core, model)

        register_lines = []
        for start in range(0, 32, 4):
            entries = [
                f"x{index:02d}={core.registers[index]:08X}"
                for index in range(start, min(start + 4, 32))
            ]
            register_lines.append("  ".join(entries))
        floating_lines = []
        for start in range(0, 32, 2):
            entries = [
                f"f{index:02d}={core.floating_registers[index]:016X}"
                for index in range(start, min(start + 2, 32))
            ]
            floating_lines.append("  ".join(entries))
        self._replace_text(
            self.registers,
            "Registros enteros:\n"
            + "\n".join(register_lines)
            + "\n\nRegistros de punto flotante:\n"
            + "\n".join(floating_lines),
        )

        memory_lines = [
            f"0x{address:04X}: "
            + " ".join(f"{byte:02X}" for byte in core.memory[address : address + 16])
            for address in range(0, len(core.memory), 16)
        ]
        self._replace_text(self.memory, "\n".join(memory_lines))

        if core.pipeline is not None:
            pipe = core.pipeline
            stages_data = (
                ("IF", (pipe.stage_valid >> 0) & 1, pipe.if_pc, pipe.if_instr),
                ("ID", (pipe.stage_valid >> 1) & 1, pipe.id_pc, pipe.id_instr),
                ("EX", (pipe.stage_valid >> 2) & 1, pipe.ex_pc, pipe.ex_instr),
                ("MEM", (pipe.stage_valid >> 3) & 1, pipe.mem_pc, pipe.mem_instr),
                ("WB", (pipe.stage_valid >> 4) & 1, pipe.wb_pc, pipe.wb_instr),
            )
            stage_rows = [
                "Etapa | Valida | PC         | Instruccion",
                "------+--------+------------+------------------",
            ]
            for name, valid, pc_val, instr_val in stages_data:
                if valid:
                    pc_str = f"0x{pc_val:08X}"
                    instr_str = f"0x{instr_val:08X}"
                else:
                    pc_str = "----      "
                    instr_str = "(burbuja)"
                stage_rows.append(
                    f"{name:<5} | {'si' if valid else 'no':<6} | {pc_str} | {instr_str}"
                )

            active_blocks = [
                label
                for label, flag in (
                    ("PC", not pipe.stall_active),
                    ("IMEM", pipe.active_imem),
                    ("Decoder/ImmGen", pipe.active_decoder),
                    ("RegFile", pipe.active_regfile),
                    ("ALU", pipe.active_alu),
                    ("FPU", pipe.active_fpu),
                    ("DMEM", pipe.active_dmem),
                )
                if flag
            ]
            blocks_text = ", ".join(active_blocks) if active_blocks else "Ninguno"

            if model == "pipeline":
                fwd_a = FORWARD_LABELS.get(pipe.forward_a, f"{pipe.forward_a:02b}")
                fwd_b = FORWARD_LABELS.get(pipe.forward_b, f"{pipe.forward_b:02b}")
                fwd_text = (
                    f"Forwarding A (rs1): {fwd_a}\n"
                    f"Forwarding B (rs2): {fwd_b}\n"
                )
            else:
                fwd_text = "Forwarding: No disponible (resolucion por stalls)\n"

            detail = (
                f"Procesador {slot} - {MODEL_LABELS[model]}\n"
                f"Imagen: {image_name}\n\n"
                + "\n".join(stage_rows)
                + "\n\nControl de riesgos (Hazards):\n"
                f"  Stall activo : {'SI' if pipe.stall_active else 'no'}\n"
                f"  Flush activo : {'SI' if pipe.flush_active else 'no'}\n"
                + fwd_text
                + f"\nBloques activos en este ciclo:\n  {blocks_text}"
            )
        else:
            if model == "multiciclo":
                detail = (
                    "Este modelo no usa pipeline segmentado; muestra su estado "
                    "multiciclo actual.\n"
                )
            else:
                detail = (
                    "Este nucleo completa cada instruccion en un ciclo; no tiene "
                    "etapas IF/ID/EX/MEM/WB simultaneas.\n"
                )
            detail += (
                f"\nProcesador {slot}\n"
                f"Imagen: {image_name}\n"
                f"Direccion de instruccion activa: 0x{core.instruction_pc:08X}\n"
                f"Palabra decodificada: 0x{core.instruction:08X}\n"
                f"Proxima instruccion en PC 0x{core.pc:08X}: "
                f"0x{core.fetch_instruction:08X}\n"
                f"Etapa/estado observable: {core.stage}\n"
                "\nLa deteccion y pausa por hazards requiere un nucleo pipeline."
            )
        self._replace_text(self.pipeline, detail)


class ProcessorGui:
    def __init__(self, root: tk.Tk) -> None:
        self.root = root
        self.root.title("Simulador RV32 - ejecucion y observabilidad")

        # Adaptar geometria al tamano real del monitor y maximizar si es posible
        screen_w = self.root.winfo_screenwidth()
        screen_h = self.root.winfo_screenheight()
        self.root.minsize(min(780, screen_w - 40), min(560, screen_h - 80))
        self.root.geometry(
            f"{min(1160, screen_w - 40)}x{min(720, screen_h - 80)}+10+10"
        )
        try:
            self.root.state("zoomed")
        except tk.TclError:
            pass

        self.root.protocol("WM_DELETE_WINDOW", self.close)

        self.events: queue.Queue[tuple[str, object]] = queue.Queue()
        self.requests: queue.Queue[int] = queue.Queue()
        self.stop_event: threading.Event | None = None
        self.session_thread: threading.Thread | None = None
        self.session_ready = False
        self.pending_step = False
        self.running = False
        self.after_id: str | None = None
        self.last_snapshot: SimulationSnapshot | None = None
        self.run_history: list[RunRecord] = []
        self.run_counter = 0
        self.active_run_id: int | None = None
        self.run_started_at = ""
        self.run_image = IMAGE.name
        self.run_models: tuple[str, str] = ("uniciclo", "multiciclo")
        self.run_outcome: str | None = None
        self.metric_cycles = [0, 0]
        self.metric_stalls = [0, 0]
        self.metric_flushes = [0, 0]
        self.metric_halted = [False, False]
        self.metric_last_cycle: int | None = None

        container = ttk.Frame(root, padding=10)
        container.pack(fill="both", expand=True)

        header = ttk.Frame(container)
        header.pack(fill="x", pady=(0, 6))
        ttk.Label(
            header,
            text="Simulador de procesadores RV32",
            font=("Segoe UI", 14, "bold"),
        ).pack(side="left")
        ttk.Label(
            header,
            text="  |  Comparacion simultanea de arquitecturas, riesgos y latencias",
            foreground="#475569",
        ).pack(side="left")

        controls = ttk.LabelFrame(container, text="Ejecucion", padding=6)
        controls.pack(fill="x", pady=(0, 8))

        ttk.Label(controls, text="Modo:").grid(row=0, column=0, sticky="w")
        self.mode = tk.StringVar(value=EXECUTION_MODES[0])
        self.mode_selector = ttk.Combobox(
            controls,
            textvariable=self.mode,
            values=EXECUTION_MODES,
            state="readonly",
            width=19,
        )
        self.mode_selector.grid(row=0, column=1, padx=(4, 8), sticky="w")
        self.mode_selector.bind("<<ComboboxSelected>>", self._mode_changed)

        ttk.Label(controls, text="Hz:").grid(row=0, column=2, sticky="w")
        self.rate = tk.StringVar(value="10")
        self.rate_spinbox = ttk.Spinbox(
            controls, from_=1, to=200, textvariable=self.rate, width=5
        )
        self.rate_spinbox.grid(row=0, column=3, padx=(4, 8), sticky="w")

        btn_frame = ttk.Frame(controls)
        btn_frame.grid(row=0, column=4, columnspan=6, sticky="w")
        self.start_button = ttk.Button(
            btn_frame, text="Iniciar / reiniciar", command=self.start
        )
        self.start_button.pack(side="left", padx=2)
        self.step_button = ttk.Button(
            btn_frame, text="Paso (1 ciclo)", command=self.step, state="disabled"
        )
        self.step_button.pack(side="left", padx=2)
        self.run_button = ttk.Button(
            btn_frame, text="Ejecutar / continuar", command=self.run, state="disabled"
        )
        self.run_button.pack(side="left", padx=2)
        self.pause_button = ttk.Button(
            btn_frame, text="Pausar", command=self.pause, state="disabled"
        )
        self.pause_button.pack(side="left", padx=2)
        self.stop_button = ttk.Button(
            btn_frame, text="Detener sesion", command=self.stop, state="disabled"
        )
        self.stop_button.pack(side="left", padx=2)

        self.hazard_enabled = tk.BooleanVar(value=False)
        self.hazard_checkbox = ttk.Checkbutton(
            controls,
            text="Pausar ante hazard",
            variable=self.hazard_enabled,
        )
        self.hazard_checkbox.grid(row=1, column=0, columnspan=2, sticky="w", pady=(6, 0))
        self.hazard_info = tk.StringVar(value="")
        self.hazard_label = ttk.Label(
            controls,
            textvariable=self.hazard_info,
            foreground="#2f5d3a",
        )
        self.hazard_label.grid(row=1, column=2, columnspan=4, sticky="w", pady=(6, 0))

        img_frame = ttk.Frame(controls)
        img_frame.grid(row=1, column=6, columnspan=4, sticky="e", pady=(6, 0))
        ttk.Label(img_frame, text="Imagen (.hex):").pack(side="left", padx=(4, 4))
        available_imgs = _available_images()
        self.selected_image = tk.StringVar(value=IMAGE.name)
        self.selected_image_path = IMAGE
        self.image_selector = ttk.Combobox(
            img_frame,
            textvariable=self.selected_image,
            values=available_imgs,
            state="readonly",
            width=20,
        )
        self.image_selector.bind(
            "<<ComboboxSelected>>", self._select_builtin_image
        )
        self.image_selector.pack(side="left")
        self.load_image_button = ttk.Button(
            img_frame,
            text="Cargar BIN/HEX...",
            command=self._browse_image,
        )
        self.load_image_button.pack(side="left", padx=(6, 0))
        controls.columnconfigure(9, weight=1)

        self.view_tabs = ttk.Notebook(container)
        self.view_tabs.pack(fill="both", expand=True)
        execution_tab = ttk.Frame(self.view_tabs, padding=(0, 4, 0, 0))
        history_tab = ttk.Frame(self.view_tabs, padding=6)
        self.view_tabs.add(execution_tab, text="Ejecucion")
        self.view_tabs.add(history_tab, text="Historial (10 pares)")

        self._build_metrics_table(execution_tab)
        panel_frame = ttk.Frame(execution_tab)
        panel_frame.pack(fill="both", expand=True, pady=(6, 0))
        self.processors = (
            ProcessorPanel(
                panel_frame, "Procesador 1", "pipeline", self._update_hazard_controls
            ),
            ProcessorPanel(
                panel_frame,
                "Procesador 2",
                "pipeline_stall",
                self._update_hazard_controls,
            ),
        )
        for index, panel in enumerate(self.processors):
            panel.frame.grid(
                row=0,
                column=index,
                sticky="nsew",
                padx=(0, 4) if index == 0 else (4, 0),
            )
        panel_frame.columnconfigure(0, weight=1, uniform="cores")
        panel_frame.columnconfigure(1, weight=1, uniform="cores")
        panel_frame.rowconfigure(0, weight=1)

        self._build_history_table(history_tab)
        self._update_hazard_controls()
        self.root.after(100, self._drain_events)
        self._mode_changed()

    def _select_builtin_image(self, _event: tk.Event | None = None) -> None:
        if _event is not None and _event.widget is not self.image_selector:
            return
        self.selected_image_path = (
            ROOT / "src" / "tb" / self.selected_image.get()
        )

    def _browse_image(self) -> None:
        selected_path = filedialog.askopenfilename(
            parent=self.root,
            title="Seleccionar programa RV32",
            initialdir=str(self.selected_image_path.parent),
            filetypes=(
                ("Imagenes RV32 BIN/HEX", "*.bin *.hex"),
                ("Binario raw", "*.bin"),
                ("Imagen hexadecimal", "*.hex"),
                ("Todos los archivos", "*.*"),
            ),
        )
        if not selected_path:
            return
        image_path = Path(selected_path).resolve()
        if image_path.suffix.lower() not in (".bin", ".hex"):
            messagebox.showerror(
                "Formato no compatible",
                "Selecciona un archivo BIN raw o HEX de bytes.",
                parent=self.root,
            )
            return
        self.selected_image_path = image_path
        self.selected_image.set(image_path.name)

    def _build_metrics_table(self, parent: ttk.Frame) -> None:
        metrics_frame = ttk.LabelFrame(
            parent,
            text="Metricas de la ejecucion actual",
            padding=(6, 2),
        )
        metrics_frame.pack(fill="x")
        self.metrics_table = ttk.Treeview(
            metrics_frame,
            columns=("metric", "processor_1", "processor_2"),
            show="headings",
            height=5,
        )
        self.metrics_table.heading("metric", text="Metrica")
        self.metrics_table.heading("processor_1", text="Procesador 1")
        self.metrics_table.heading("processor_2", text="Procesador 2")
        self.metrics_table.column(
            "metric", width=160, minwidth=110, anchor="w", stretch=True
        )
        self.metrics_table.column(
            "processor_1", width=150, minwidth=90, anchor="center", stretch=True
        )
        self.metrics_table.column(
            "processor_2", width=150, minwidth=90, anchor="center", stretch=True
        )
        self.metrics_table.pack(fill="x", expand=True)
        self.metric_items: dict[str, str] = {}
        for key, label in (
            ("model", "Modelo"),
            ("cycles", "Ciclos ejecutados"),
            ("time", "Tiempo simulado (ns)"),
            ("retired", "Instrucciones retiradas"),
            ("cpi", "CPI"),
            ("stalls", "Ciclos con stall"),
            ("flushes", "Ciclos con flush"),
        ):
            self.metric_items[key] = self.metrics_table.insert(
                "", "end", values=(label, "--", "--")
            )

    def _build_history_table(self, parent: ttk.Frame) -> None:
        ttk.Label(
            parent,
            text=(
                "Ultimas 10 ejecuciones pareadas: cada fila contiene metricas "
                "de ambos procesadores (hasta 20 resultados)."
            ),
        ).pack(anchor="w", pady=(0, 6))
        columns = (
            "run",
            "started",
            "image",
            "result",
            "p1_model",
            "p1_cycles",
            "p1_time",
            "p1_retired",
            "p1_cpi",
            "p1_stalls",
            "p1_flushes",
            "p2_model",
            "p2_cycles",
            "p2_time",
            "p2_retired",
            "p2_cpi",
            "p2_stalls",
            "p2_flushes",
        )
        self.history_table = ttk.Treeview(
            parent,
            columns=columns,
            show="headings",
            height=16,
        )
        headings = {
            "run": "Ejecucion",
            "started": "Fecha / hora",
            "image": "Imagen",
            "result": "Resultado",
            "p1_model": "P1 modelo",
            "p1_cycles": "P1 ciclos",
            "p1_time": "P1 tiempo ns",
            "p1_retired": "P1 retiradas",
            "p1_cpi": "P1 CPI",
            "p1_stalls": "P1 stalls",
            "p1_flushes": "P1 flushes",
            "p2_model": "P2 modelo",
            "p2_cycles": "P2 ciclos",
            "p2_time": "P2 tiempo ns",
            "p2_retired": "P2 retiradas",
            "p2_cpi": "P2 CPI",
            "p2_stalls": "P2 stalls",
            "p2_flushes": "P2 flushes",
        }
        for column in columns:
            self.history_table.heading(column, text=headings[column])
            self.history_table.column(
                column,
                width=95 if column not in ("started", "image", "result") else 140,
                anchor="center",
                stretch=False,
            )
        scrollbar = ttk.Scrollbar(
            parent, orient="horizontal", command=self.history_table.xview
        )
        self.history_table.configure(xscrollcommand=scrollbar.set)
        self.history_table.pack(fill="both", expand=True)
        scrollbar.pack(fill="x")

    @staticmethod
    def _cpi(cycles: int, retired: int) -> str:
        return f"{cycles / retired:.3f}" if retired else "--"

    def _update_metrics_table(self, snapshot: SimulationSnapshot | None) -> None:
        if snapshot is None or self.active_run_id is None:
            values = {
                "model": ("--", "--"),
                "cycles": ("--", "--"),
                "time": ("--", "--"),
                "retired": ("--", "--"),
                "cpi": ("--", "--"),
                "stalls": ("--", "--"),
                "flushes": ("--", "--"),
            }
        else:
            values = {
                "model": tuple(MODEL_LABELS[key] for key in self.run_models),
                "cycles": tuple(str(value) for value in self.metric_cycles),
                "time": tuple(
                    _format_ns(
                        self.metric_cycles[index]
                        * MODEL_CYCLE_NS.get(self.run_models[index], 10.0)
                    )
                    for index in range(2)
                ),
                "retired": tuple(str(core.retired) for core in snapshot.cores),
                "cpi": tuple(
                    self._cpi(self.metric_cycles[index], core.retired)
                    for index, core in enumerate(snapshot.cores)
                ),
                "stalls": tuple(str(value) for value in self.metric_stalls),
                "flushes": tuple(str(value) for value in self.metric_flushes),
            }
        for key, row_id in self.metric_items.items():
            label = self.metrics_table.item(row_id, "values")[0]
            self.metrics_table.item(row_id, values=(label, *values[key]))

    def _refresh_history_table(self) -> None:
        for item in self.history_table.get_children():
            self.history_table.delete(item)
        for record in reversed(self.run_history):
            first, second = record.processors
            values = (
                record.run,
                record.started,
                record.image,
                record.result,
                first.model,
                first.cycles,
                first.time_ns,
                first.retired,
                first.cpi,
                first.stalls,
                first.flushes,
                second.model,
                second.cycles,
                second.time_ns,
                second.retired,
                second.cpi,
                second.stalls,
                second.flushes,
            )
            self.history_table.insert("", "end", values=values)

    def _finish_history(self) -> None:
        if self.active_run_id is None:
            return
        snapshot = self.last_snapshot
        processors: list[ProcessorMetrics] = []
        for index, model in enumerate(self.run_models):
            retired = snapshot.cores[index].retired if snapshot is not None else 0
            cycles = self.metric_cycles[index]
            cycle_ns = MODEL_CYCLE_NS.get(model, 10.0)
            processors.append(
                ProcessorMetrics(
                    model=MODEL_LABELS[model],
                    cycles=cycles,
                    time_ns=_format_ns(cycles * cycle_ns),
                    retired=retired,
                    cpi=self._cpi(cycles, retired),
                    stalls=self.metric_stalls[index],
                    flushes=self.metric_flushes[index],
                )
            )
        complete = bool(snapshot and all(core.halted for core in snapshot.cores))
        result = self.run_outcome or ("Completada" if complete else "Detenida")
        self.run_history.append(
            RunRecord(
                run=self.active_run_id,
                started=self.run_started_at,
                image=self.run_image,
                result=result,
                processors=(processors[0], processors[1]),
            )
        )
        self.run_history = self.run_history[-10:]
        self._refresh_history_table()
        self.active_run_id = None

    def _update_hazard_controls(self) -> None:
        has_pipeline = any(
            panel.model.get() in PIPELINE_MODELS for panel in self.processors
        )
        if has_pipeline:
            self.hazard_checkbox.configure(state="normal")
            self.hazard_info.set(
                "Detiene la ejecucion continua al detectar stall o flush."
            )
            self.hazard_label.configure(foreground="#2f5d3a")
        else:
            self.hazard_enabled.set(False)
            self.hazard_checkbox.configure(state="disabled")
            self.hazard_info.set(
                "Selecciona un modelo pipeline para habilitar pausa por hazards."
            )
            self.hazard_label.configure(foreground="#8a3b12")

    def _mode_changed(self, _event: tk.Event | None = None) -> None:
        if _event is not None and _event.widget is not self.mode_selector:
            return
        mode = self.mode.get()
        self.rate_spinbox.configure(
            state="normal" if mode == "Ritmo configurable" else "disabled"
        )
        if mode == EXECUTION_MODES[0]:
            self.pause()
            self.run_button.configure(state="disabled")
        else:
            self.run_button.configure(
                state="normal" if self.session_ready else "disabled"
            )

    def start(self) -> None:
        tools = {name: shutil.which(name) for name in ("vlib", "vlog", "vsim")}
        missing = [name for name, path in tools.items() if path is None]
        if missing:
            messagebox.showerror(
                "Questa no encontrado",
                "No se encontraron estas herramientas en PATH: "
                + ", ".join(missing),
            )
            return

        if self.session_thread is not None and self.session_thread.is_alive():
            self.run_outcome = "Detenida"
            self.stop_event.set()
            self.start_button.configure(state="disabled")
            self.root.after(100, self._restart_when_stopped)
            return
        self._launch_session(
            {name: path for name, path in tools.items() if path is not None}
        )

    def _restart_when_stopped(self) -> None:
        if self.session_thread is not None and self.session_thread.is_alive():
            self.root.after(100, self._restart_when_stopped)
            return
        tools = {name: shutil.which(name) for name in ("vlib", "vlog", "vsim")}
        if any(path is None for path in tools.values()):
            self.start_button.configure(state="normal")
            return
        self._launch_session(
            {name: path for name, path in tools.items() if path is not None}
        )

    def _launch_session(self, tools: dict[str, str]) -> None:
        model_keys = (
            self.processors[0].model.get(),
            self.processors[1].model.get(),
        )
        image_path = self.selected_image_path
        self.run_counter += 1
        self.active_run_id = self.run_counter
        self.run_started_at = datetime.now().astimezone().strftime(
            "%Y-%m-%d %H:%M:%S"
        )
        self.run_image = image_path.name
        self.run_models = model_keys
        self.run_outcome = None
        self.metric_cycles = [0, 0]
        self.metric_stalls = [0, 0]
        self.metric_flushes = [0, 0]
        self.metric_halted = [False, False]
        self.metric_last_cycle = None
        self.events = queue.Queue()
        self.requests = queue.Queue()
        self.stop_event = threading.Event()
        self.session_ready = False
        self.pending_step = False
        self.last_snapshot = None
        self._update_metrics_table(None)
        self.pause()
        for panel in self.processors:
            panel.status.set("Preparando simulacion...")
            panel.hw_diagram.redraw()
        self.start_button.configure(state="disabled")
        self.step_button.configure(state="disabled")
        self.run_button.configure(state="disabled")
        self.pause_button.configure(state="disabled")
        self.stop_button.configure(state="normal")
        self.image_selector.configure(state="disabled")
        self.load_image_button.configure(state="disabled")
        for panel in self.processors:
            panel.selector.configure(state="disabled")
        self.session_thread = threading.Thread(
            target=self._session_worker,
            args=(model_keys, tools, self.requests, self.stop_event, image_path),
        )
        self.session_thread.start()

    def _session_worker(
        self,
        model_keys: tuple[str, str],
        tools: dict[str, str],
        requests: queue.Queue[int],
        stop_event: threading.Event,
        image_path: Path,
    ) -> None:
        try:
            run_interactive_session(
                model_keys,
                tools,
                requests,
                stop_event,
                lambda event, value: self.events.put((event, value)),
                image_path=image_path,
            )
        except (OSError, SimulationError) as error:
            self.events.put(("error", str(error)))
        finally:
            self.events.put(("stopped", None))

    def step(self) -> None:
        if self.session_ready and not self.pending_step and not self._both_halted():
            self.pending_step = True
            self.requests.put(1)

    def run(self) -> None:
        if not self.session_ready or self.mode.get() == EXECUTION_MODES[0]:
            return
        self.running = True
        self.pause_button.configure(state="normal")
        self.run_button.configure(state="disabled")
        self._schedule_step(0)

    def pause(self) -> None:
        self.running = False
        if self.after_id is not None:
            self.root.after_cancel(self.after_id)
            self.after_id = None
        self.pause_button.configure(state="disabled")
        if self.session_ready and self.mode.get() != EXECUTION_MODES[0]:
            self.run_button.configure(state="normal")

    def _schedule_step(self, delay_ms: int | None = None) -> None:
        if not self.running or self.pending_step:
            return
        if self._both_halted():
            self.pause()
            return
        if delay_ms is None:
            if self.mode.get() == "Ritmo configurable":
                try:
                    rate = int(self.rate.get())
                except ValueError:
                    self.pause()
                    messagebox.showerror(
                        "Ritmo invalido",
                        "Ingresa un numero entero entre 1 y 200 ciclos por segundo.",
                    )
                    return
                if not 1 <= rate <= 200:
                    self.pause()
                    messagebox.showerror(
                        "Ritmo invalido",
                        "El ritmo debe estar entre 1 y 200 ciclos por segundo.",
                    )
                    return
                delay_ms = max(1, round(1000 / rate))
            else:
                delay_ms = 0
        self.after_id = self.root.after(delay_ms, self._send_continuous_step)

    def _send_continuous_step(self) -> None:
        self.after_id = None
        if self.running and not self.pending_step and not self._both_halted():
            self.pending_step = True
            self.requests.put(1)

    def stop(self) -> None:
        self.pause()
        if self.active_run_id is not None:
            self.run_outcome = "Detenida"
        if self.stop_event is not None:
            self.stop_event.set()
        self.step_button.configure(state="disabled")
        self.run_button.configure(state="disabled")
        self.pause_button.configure(state="disabled")
        self.stop_button.configure(state="disabled")

    def _both_halted(self) -> bool:
        return bool(
            self.last_snapshot
            and all(core.halted for core in self.last_snapshot.cores)
        )

    def _accumulate_metric_counters(
        self, snapshot: SimulationSnapshot, is_initial: bool
    ) -> None:
        if is_initial or self.metric_last_cycle is None:
            self.metric_last_cycle = snapshot.cycle
            self.metric_halted = [core.halted for core in snapshot.cores]
            return

        cycle_delta = max(0, snapshot.cycle - self.metric_last_cycle)
        for index, core in enumerate(snapshot.cores):
            if self.metric_halted[index]:
                continue
            self.metric_cycles[index] += cycle_delta
            if cycle_delta and core.pipeline is not None:
                if core.pipeline.stall_active:
                    self.metric_stalls[index] += cycle_delta
                if core.pipeline.flush_active:
                    self.metric_flushes[index] += cycle_delta
        self.metric_last_cycle = snapshot.cycle
        self.metric_halted = [core.halted for core in snapshot.cores]

    def _handle_snapshot(
        self, snapshot: SimulationSnapshot, is_initial: bool = False
    ) -> None:
        self.last_snapshot = snapshot
        self._accumulate_metric_counters(snapshot, is_initial)
        self._update_metrics_table(snapshot)
        image_name = self.selected_image_path.name
        hazard_panels: list[ProcessorPanel] = []
        for index, (panel, core) in enumerate(
            zip(self.processors, snapshot.cores), start=1
        ):
            panel.update_snapshot(
                snapshot,
                core,
                panel.model.get(),
                index,
                image_name,
                self.metric_cycles[index - 1],
            )
            if (
                core.pipeline is not None
                and (core.pipeline.stall_active or core.pipeline.flush_active)
            ):
                hazard_panels.append(panel)

        self.pending_step = False
        if self._both_halted():
            self.running = False
            if self.after_id is not None:
                self.root.after_cancel(self.after_id)
                self.after_id = None
            self.run_button.configure(state="disabled")
            self.pause_button.configure(state="disabled")
        elif (
            not is_initial
            and self.running
            and self.hazard_enabled.get()
            and hazard_panels
        ):
            self.pause()
            for panel in hazard_panels:
                if not panel.status.get().startswith("Procesador detenido"):
                    panel.status.set("Pausado por hazard")
        elif self.running:
            self._schedule_step()

    def _drain_events(self) -> None:
        while True:
            try:
                event, value = self.events.get_nowait()
            except queue.Empty:
                break

            if event == "status":
                for panel in self.processors:
                    panel.status.set(str(value))
            elif event in ("ready", "snapshot"):
                self.session_ready = True
                self.step_button.configure(state="normal")
                self.stop_button.configure(state="normal")
                self._handle_snapshot(value, is_initial=(event == "ready"))
                if event == "ready" and self.mode.get() != EXECUTION_MODES[0]:
                    self.run()
            elif event == "error":
                self.run_outcome = "Error"
                self.running = False
                for panel in self.processors:
                    panel.status.set(f"Error: {value}")
                self.step_button.configure(state="disabled")
                self.run_button.configure(state="disabled")
                self.pause_button.configure(state="disabled")
            elif event == "stopped":
                self._finish_history()
                self.session_ready = False
                self.pending_step = False
                self.running = False
                self.start_button.configure(state="normal")
                self.step_button.configure(state="disabled")
                self.run_button.configure(state="disabled")
                self.pause_button.configure(state="disabled")
                self.stop_button.configure(state="disabled")
                self.image_selector.configure(state="readonly")
                self.load_image_button.configure(state="normal")
                for panel in self.processors:
                    panel.selector.configure(state="normal")
                    if not panel.status.get().startswith("Error:"):
                        panel.status.set(
                            "Procesador detenido"
                            if self._both_halted()
                            else "Sesion detenida"
                        )
        self.root.after(50, self._drain_events)

    def close(self) -> None:
        self.running = False
        if self.after_id is not None:
            self.root.after_cancel(self.after_id)
        if self.stop_event is not None:
            self.stop_event.set()
        if self.session_thread is not None:
            self.session_thread.join(timeout=3)
        self.root.destroy()


def main() -> None:
    root = tk.Tk()
    ProcessorGui(root)
    root.mainloop()


if __name__ == "__main__":
    main()