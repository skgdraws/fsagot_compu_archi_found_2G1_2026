#!/usr/bin/env python3
"""Interfaz Tkinter para observar y ejecutar dos nucleos RV32."""

from __future__ import annotations

from collections import deque
from datetime import datetime
import queue
import shutil
import threading
import time
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, messagebox, scrolledtext, ttk

from rv32_gui_sim import (
    CoreSnapshot,
    PIPELINE_STAGES,
    SimulationError,
    SimulationSnapshot,
    read_instruction_image,
    run_interactive_session,
)


MODEL_CHOICES = (
    ("uniciclo", "Uniciclo", True),
    ("multiciclo", "Multiciclo", True),
    ("pipeline_stall", "Pipeline con stalls", True),
    ("pipeline_forwarding", "Pipeline con forwarding", True),
)
MODEL_LABELS = {choice[0]: choice[1] for choice in MODEL_CHOICES}
EXECUTION_MODES = ("Paso a paso", "Ritmo configurable", "Ejecucion completa")
METRIC_ROWS = (
    ("cycles", "Ciclos"),
    ("retired", "Instrucciones retiradas"),
    ("ipc", "IPC (instrucciones/ciclo)"),
    ("cpi", "CPI (ciclos/instruccion)"),
    ("sim_time", "Tiempo simulado (ns)"),
    ("wall_time", "Tiempo real (s)"),
)
IMAGE_CHOICES = (
    ("rv32_core_test.hex", "Suite RV32GC"),
    ("hazards_test.hex", "Prueba de hazards"),
)
IMAGE_LABELS = {label: filename for filename, label in IMAGE_CHOICES}


class ProcessorPanel:
    def __init__(self, parent: ttk.Frame, title: str, initial_model: str) -> None:
        self.frame = ttk.LabelFrame(parent, text=title, padding=10)
        self.model = tk.StringVar(value=initial_model)
        self.status = tk.StringVar(value="Esperando simulacion")
        self.summary = tk.StringVar(value="Ciclo: --    Tiempo simulado: -- ns")
        self.pc = tk.StringVar(value="PC: --")
        self.instruction = tk.StringVar(value="Instruccion: --")
        self.stage = tk.StringVar(value="Estado: --")
        self.retired = tk.StringVar(value="Retiradas: --")
        self.trap = tk.StringVar(value="Trap: --")
        self.pipeline_status = tk.StringVar(value="")
        self.selected_image_label = IMAGE_CHOICES[0][1]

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
        self.selector.pack(side="left", padx=(8, 0))

        ttk.Label(self.frame, textvariable=self.status).grid(
            row=1, column=0, sticky="w", pady=(5, 0)
        )
        ttk.Label(
            self.frame, textvariable=self.summary, font=("Segoe UI", 10, "bold")
        ).grid(row=2, column=0, sticky="w", pady=(6, 4))

        self.tabs = ttk.Notebook(self.frame)
        self.tabs.grid(row=3, column=0, sticky="nsew")
        state_tab = ttk.Frame(self.tabs, padding=8)
        registers_tab = ttk.Frame(self.tabs, padding=8)
        memory_tab = ttk.Frame(self.tabs, padding=8)
        pipeline_tab = ttk.Frame(self.tabs, padding=8)
        self.tabs.add(state_tab, text="Estado")
        self.tabs.add(registers_tab, text="Registros")
        self.tabs.add(memory_tab, text="Memoria")
        self.tabs.add(pipeline_tab, text="Estado del pipeline")

        for row, variable in enumerate(
            (self.pc, self.instruction, self.stage, self.retired, self.trap)
        ):
            ttk.Label(
                state_tab, textvariable=variable, font=("Consolas", 10)
            ).grid(row=row, column=0, sticky="w", pady=3)
        ttk.Label(
            state_tab,
            textvariable=self.pipeline_status,
            font=("Consolas", 9),
            wraplength=410,
        ).grid(row=5, column=0, sticky="w", pady=(10, 0))

        self.registers = self._text_view(registers_tab)
        self.memory = self._text_view(memory_tab)
        self.pipeline_stages = ttk.Treeview(
            pipeline_tab,
            columns=("stage", "valid", "pc", "instruction"),
            show="headings",
            height=len(PIPELINE_STAGES),
        )
        self.pipeline_stages.heading("stage", text="Etapa")
        self.pipeline_stages.heading("valid", text="Valida")
        self.pipeline_stages.heading("pc", text="PC")
        self.pipeline_stages.heading("instruction", text="Instruccion")
        self.pipeline_stages.column("stage", width=55, stretch=False, anchor="center")
        self.pipeline_stages.column("valid", width=65, stretch=False, anchor="center")
        self.pipeline_stages.column("pc", width=120, anchor="center")
        self.pipeline_stages.column("instruction", width=135, anchor="center")
        self.pipeline_stages.pack(fill="x", expand=False, pady=(0, 6))
        for stage_name in PIPELINE_STAGES:
            self.pipeline_stages.insert(
                "", "end", iid=stage_name, values=(stage_name, "--", "--", "--")
            )
        self.pipeline = self._text_view(pipeline_tab)
        self.frame.columnconfigure(0, weight=1)
        self.frame.rowconfigure(3, weight=1)
        self.frame.bind("<Configure>", self._update_wraplength)

    @staticmethod
    def _text_view(parent: ttk.Frame) -> scrolledtext.ScrolledText:
        view = scrolledtext.ScrolledText(
            parent,
            height=16,
            wrap="none",
            state="disabled",
            font=("Consolas", 9),
        )
        view.pack(fill="both", expand=True)
        return view

    def _update_model_label(self) -> None:
        self.selected_label.set(MODEL_LABELS[self.model.get()])

    def _update_wraplength(self, event: tk.Event) -> None:
        for child in self.tabs.winfo_children():
            for label in child.winfo_children():
                if isinstance(label, ttk.Label):
                    label.configure(wraplength=max(200, event.width - 30))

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
        slot_image_label: str,
    ) -> None:
        self.summary.set(
            f"Ciclo: {snapshot.cycle}    Tiempo simulado: {snapshot.time_ns} ns"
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

        register_lines = []
        for start in range(0, 32, 4):
            entries = [
                f"x{index:02d}={core.registers[index]:08X}"
                for index in range(start, min(start + 4, 32))
            ]
            register_lines.append("    ".join(entries))
        floating_lines = []
        for start in range(0, 32, 2):
            entries = [
                f"f{index:02d}={core.floating_registers[index]:016X}"
                for index in range(start, min(start + 2, 32))
            ]
            floating_lines.append("    ".join(entries))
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

        stage_by_name = {stage.name: stage for stage in core.pipeline_stages}
        for stage_name in PIPELINE_STAGES:
            stage = stage_by_name.get(stage_name)
            if not core.pipeline_model:
                stage_values = (stage_name, "No aplica", "--", "--")
            elif stage is None:
                stage_values = (stage_name, "--", "--", "--")
            elif not stage.valid:
                stage_values = (stage_name, "no", "--------", "--------")
            else:
                stage_values = (
                    stage_name,
                    "si",
                    f"0x{stage.pc:08X}",
                    f"0x{stage.instruction:08X}",
                )
            self.pipeline_stages.item(stage_name, values=stage_values)

        if core.pipeline_model:
            detail = f"Imagen: {slot_image_label}\n"
            forward_a, forward_b = core.forwarding
            detail += (
                f"Stall: {'activo' if core.stall_active else 'no'}"
                f"    Hazard de datos: {'si' if core.hazard_active else 'no'}"
                f"    Flush: {'activo' if core.flush_active else 'no'}\n"
                f"Forward A/B: {forward_a:02b} / {forward_b:02b}"
            )
        elif model == "multiciclo":
            detail = (
                f"Imagen: {slot_image_label}\n"
                "Este modelo no usa pipeline segmentado; muestra su estado "
                "multiciclo actual."
            )
        else:
            detail = (
                f"Imagen: {slot_image_label}\n"
                "Este nucleo completa cada instruccion en un ciclo; no tiene "
                "etapas IF/ID/EX/MEM/WB simultaneas."
            )
        detail += (
            f"\n\nProcesador {slot}\n"
            f"Imagen: {slot_image_label}\n"
            f"Direccion de instruccion activa: 0x{core.instruction_pc:08X}\n"
            f"Palabra decodificada: 0x{core.instruction:08X}\n"
            f"Proxima instruccion en PC 0x{core.pc:08X}: "
            f"0x{core.fetch_instruction:08X}\n"
            f"Etapa/estado observable: {core.stage}\n"
        )
        self.pipeline_status.set(f"Imagen de instrucciones: {slot_image_label}")
        self._replace_text(self.pipeline, detail)


class ProcessorGui:
    def __init__(self, root: tk.Tk) -> None:
        self.root = root
        self.root.title("Simulador RV32 - ejecucion y observabilidad")
        self.root.minsize(1100, 820)
        self.root.protocol("WM_DELETE_WINDOW", self.close)

        self.events: queue.Queue[tuple[int, str, object]] = queue.Queue()
        self.requests: queue.Queue[int] = queue.Queue()
        self.stop_event: threading.Event | None = None
        self.session_thread: threading.Thread | None = None
        self.session_ready = False
        self.pending_step = False
        self.running = False
        self.active_hazards: set[int] = set()
        self.after_id: str | None = None
        self.last_snapshot: SimulationSnapshot | None = None
        self.run_id = 0
        self.session_started_at: float | None = None
        self.session_models: tuple[str, str] = ("", "")
        self.session_image = ""
        self.session_image_display = ""
        self.custom_image_path: str | None = None
        self.session_mode = ""
        self.session_error = ""
        self.history_run_number = 0
        self.history_runs: deque[dict[str, object]] = deque(maxlen=10)
        self.clock_after_id: str | None = None
        self.session_finalized = True

        container = ttk.Frame(root, padding=14)
        container.pack(fill="both", expand=True)
        ttk.Label(
            container,
            text="Simulador de procesadores RV32",
            font=("Segoe UI", 16, "bold"),
        ).pack(anchor="w")
        ttk.Label(
            container,
            text=(
                "Observa ciclo, tiempo simulado, PC, registros y memoria; "
                "controla el avance de ambos nucleos."
            ),
            wraplength=950,
        ).pack(anchor="w", pady=(3, 10))

        controls = ttk.LabelFrame(container, text="Ejecucion", padding=8)
        controls.pack(fill="x", pady=(0, 10))
        ttk.Label(controls, text="Modo:").grid(row=0, column=0, sticky="w")
        self.mode = tk.StringVar(value=EXECUTION_MODES[0])
        self.mode_selector = ttk.Combobox(
            controls,
            textvariable=self.mode,
            values=EXECUTION_MODES,
            state="readonly",
            width=23,
        )
        self.mode_selector.grid(row=0, column=1, padx=(5, 12), sticky="w")
        self.mode_selector.bind("<<ComboboxSelected>>", self._mode_changed)

        ttk.Label(controls, text="Programa:").grid(row=0, column=2, sticky="w")
        self.image_label = tk.StringVar(value=IMAGE_CHOICES[0][1])
        self.image_selector = ttk.Combobox(
            controls,
            textvariable=self.image_label,
            values=tuple(label for _name, label in IMAGE_CHOICES),
            state="readonly",
            width=24,
        )
        self.image_selector.grid(row=0, column=3, padx=(5, 12), sticky="w")
        self.image_selector.bind("<<ComboboxSelected>>", self._image_changed)
        self.load_image_button = ttk.Button(
            controls, text="Cargar BIN/HEX...", command=self._load_external_image
        )
        self.load_image_button.grid(row=0, column=4, padx=3, sticky="w")

        ttk.Label(controls, text="Ciclos por segundo:").grid(
            row=1, column=0, sticky="w"
        )
        self.rate = tk.StringVar(value="10")
        self.rate_spinbox = ttk.Spinbox(
            controls, from_=1, to=200, textvariable=self.rate, width=6
        )
        self.rate_spinbox.grid(row=1, column=1, padx=(5, 12), sticky="w")

        self.start_button = ttk.Button(
            controls, text="Iniciar / reiniciar", command=self.start
        )
        self.start_button.grid(row=1, column=2, padx=3)
        self.step_button = ttk.Button(
            controls, text="Paso (1 ciclo)", command=self.step, state="disabled"
        )
        self.step_button.grid(row=1, column=3, padx=3)
        self.run_button = ttk.Button(
            controls, text="Ejecutar / continuar", command=self.run, state="disabled"
        )
        self.run_button.grid(row=1, column=4, padx=3)
        self.pause_button = ttk.Button(
            controls, text="Pausar", command=self.pause, state="disabled"
        )
        self.pause_button.grid(row=1, column=5, padx=3)
        self.stop_button = ttk.Button(
            controls, text="Detener sesion", command=self.stop, state="disabled"
        )
        self.stop_button.grid(row=1, column=6, padx=3)
        controls.columnconfigure(7, weight=1)

        self.hazard_enabled = tk.BooleanVar(value=True)
        self.hazard_checkbox = ttk.Checkbutton(
            controls,
            text="Pausar ante hazard",
            variable=self.hazard_enabled,
            state="disabled",
        )
        self.hazard_checkbox.grid(row=2, column=0, columnspan=2, sticky="w", pady=(7, 0))
        ttk.Label(
            controls,
            text="Detiene la ejecucion continua al detectar un hazard en el pipeline.",
            foreground="#8a3b12",
        ).grid(row=2, column=2, columnspan=6, sticky="w", pady=(7, 0))

        self.content = ttk.Notebook(container)
        self.content.pack(fill="both", expand=True)
        execution_tab = ttk.Frame(self.content, padding=8)
        history_tab = ttk.Frame(self.content, padding=8)
        self.content.add(execution_tab, text="Ejecucion y metricas")
        self.content.add(history_tab, text="Historial (20 procesadores)")

        metrics_box = ttk.LabelFrame(
            execution_tab, text="Metricas de la ejecucion actual", padding=6
        )
        metrics_box.pack(fill="x", pady=(0, 8))
        self.metrics = ttk.Treeview(
            metrics_box,
            columns=("metric", "processor_1", "processor_2"),
            show="headings",
            height=len(METRIC_ROWS),
        )
        self.metrics.heading("metric", text="Metrica")
        self.metrics.heading("processor_1", text="Procesador 1")
        self.metrics.heading("processor_2", text="Procesador 2")
        self.metrics.column("metric", width=250, stretch=False)
        self.metrics.column("processor_1", width=250, anchor="center")
        self.metrics.column("processor_2", width=250, anchor="center")
        self.metrics.pack(fill="x", expand=True)
        for key, label in METRIC_ROWS:
            self.metrics.insert("", "end", iid=key, values=(label, "--", "--"))

        panel_frame = ttk.Frame(execution_tab)
        panel_frame.pack(fill="both", expand=True)
        self.processors = (
            ProcessorPanel(panel_frame, "Procesador 1", "pipeline_stall"),
            ProcessorPanel(panel_frame, "Procesador 2", "pipeline_forwarding"),
        )
        for panel in self.processors:
            panel.model.trace_add("write", self._refresh_hazard_control)
        for index, panel in enumerate(self.processors):
            panel.frame.grid(
                row=0,
                column=index,
                sticky="nsew",
                padx=(0, 6) if index == 0 else (6, 0),
            )
        panel_frame.columnconfigure(0, weight=1)
        panel_frame.columnconfigure(1, weight=1)
        panel_frame.rowconfigure(0, weight=1)
        self._create_history_view(history_tab)
        self.root.after(100, self._drain_events)
        self._refresh_image_label()
        self._refresh_hazard_control()
        self._mode_changed()

    def _create_history_view(self, parent: ttk.Frame) -> None:
        columns = (
            "run",
            "finished",
            "processor",
            "model",
            "image",
            "cycles",
            "sim_time",
            "retired",
            "ipc",
            "cpi",
            "wall",
            "result",
        )
        self.history = ttk.Treeview(
            parent, columns=columns, show="headings", height=20
        )
        headings = {
            "run": "#",
            "finished": "Finalizada",
            "processor": "Procesador",
            "model": "Modelo",
            "image": "Programa",
            "cycles": "Ciclos",
            "sim_time": "Tiempo sim. (ns)",
            "retired": "Retiradas",
            "ipc": "IPC",
            "cpi": "CPI",
            "wall": "Tiempo real (s)",
            "result": "Resultado",
        }
        widths = {
            "run": 45,
            "finished": 145,
            "processor": 95,
            "model": 165,
            "image": 150,
            "cycles": 70,
            "sim_time": 115,
            "retired": 85,
            "ipc": 70,
            "cpi": 70,
            "wall": 100,
            "result": 115,
        }
        for column in columns:
            self.history.heading(column, text=headings[column])
            self.history.column(
                column,
                width=widths[column],
                anchor="w" if column in ("model", "image", "result") else "center",
            )
        scrollbar = ttk.Scrollbar(parent, orient="vertical", command=self.history.yview)
        self.history.configure(yscrollcommand=scrollbar.set)
        self.history.pack(side="left", fill="both", expand=True)
        scrollbar.pack(side="right", fill="y")
        self.history_count = tk.StringVar(value="0 / 20 registros")
        ttk.Label(parent, textvariable=self.history_count).pack(anchor="e", pady=(4, 0))

    @staticmethod
    def _core_metrics(
        snapshot: SimulationSnapshot, core: CoreSnapshot, elapsed: float
    ) -> dict[str, float | int | None]:
        cycles = snapshot.cycle
        retired = core.retired
        return {
            "cycles": cycles,
            "retired": retired,
            "ipc": retired / cycles if cycles else None,
            "cpi": cycles / retired if retired else None,
            "sim_time": snapshot.time_ns,
            "wall_time": elapsed,
        }

    @staticmethod
    def _format_metric(key: str, value: float | int | None) -> str:
        if value is None:
            return "--"
        if key in ("ipc", "cpi"):
            return f"{value:.3f}"
        if key == "wall_time":
            return f"{value:.3f}"
        return str(value)

    def _update_metrics(self, snapshot: SimulationSnapshot) -> None:
        elapsed = (
            max(0.0, time.perf_counter() - self.session_started_at)
            if self.session_started_at is not None
            else 0.0
        )
        values = [
            self._core_metrics(snapshot, core, elapsed)
            for core in snapshot.cores
        ]
        for key, label in METRIC_ROWS:
            self.metrics.item(
                key,
                values=(
                    label,
                    self._format_metric(key, values[0][key]),
                    self._format_metric(key, values[1][key]),
                ),
            )
    def _refresh_elapsed_metrics(self) -> None:
        self.clock_after_id = None
        if self.session_started_at is None or self.session_finalized:
            return
        if self.last_snapshot is not None:
            self._update_metrics(self.last_snapshot)
        self.clock_after_id = self.root.after(200, self._refresh_elapsed_metrics)

    def _finalize_history(self) -> None:
        if self.session_finalized:
            return
        self.session_finalized = True
        if self.clock_after_id is not None:
            self.root.after_cancel(self.clock_after_id)
            self.clock_after_id = None

        finished_at = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        elapsed = (
            max(0.0, time.perf_counter() - self.session_started_at)
            if self.session_started_at is not None
            else 0.0
        )
        if self.last_snapshot is not None:
            self._update_metrics(self.last_snapshot)
            core_metrics: tuple[dict[str, float | int | None], ...] = tuple(
                self._core_metrics(self.last_snapshot, core, elapsed)
                for core in self.last_snapshot.cores
            )
        else:
            core_metrics = tuple(
                {
                    "cycles": 0,
                    "retired": 0,
                    "ipc": None,
                    "cpi": None,
                    "sim_time": 0,
                    "wall_time": elapsed,
                }
                for _ in range(2)
            )

        self.history_run_number += 1
        results = tuple(
            "Error"
            if self.session_error
            else "Completa"
            if self.last_snapshot is not None and core.halted
            else "Detenida"
            for core in (
                self.last_snapshot.cores
                if self.last_snapshot is not None
                else (None, None)
            )
        )
        self.history_runs.append(
            {
                "run": self.history_run_number,
                "finished": finished_at,
                "models": self.session_models,
                "image": self.session_image_display,
                "mode": self.session_mode,
                "metrics": core_metrics,
                "results": results,
            }
        )
        self._refresh_history_view()

    def _refresh_history_view(self) -> None:
        children = self.history.get_children()
        if children:
            self.history.delete(*children)
        for record in self.history_runs:
            run_number = record["run"]
            models = record["models"]
            metrics = record["metrics"]
            results = record["results"]
            for index in range(2):
                values = metrics[index]
                self.history.insert(
                    "",
                    "end",
                    iid=f"{run_number}-{index + 1}",
                    values=(
                        run_number,
                        record["finished"],
                        f"Procesador {index + 1}",
                        MODEL_LABELS.get(models[index], models[index]),
                        record["image"],
                        self._format_metric("cycles", values["cycles"]),
                        self._format_metric("sim_time", values["sim_time"]),
                        self._format_metric("retired", values["retired"]),
                        self._format_metric("ipc", values["ipc"]),
                        self._format_metric("cpi", values["cpi"]),
                        self._format_metric("wall_time", values["wall_time"]),
                        results[index],
                    ),
                )
        self.history_count.set(f"{len(self.history.get_children())} / 20 registros")

    def _image_changed(self, _event: tk.Event) -> None:
        self.custom_image_path = None
        self._refresh_image_label()

    def _load_external_image(self) -> None:
        selected_path = filedialog.askopenfilename(
            parent=self.root,
            title="Cargar programa compilado para RV32GC",
            filetypes=(
                ("Imagenes RV32 BIN/HEX", "*.bin *.hex"),
                ("Binario raw", "*.bin"),
                ("HEX de bytes", "*.hex"),
                ("Todos los archivos", "*.*"),
            ),
        )
        if not selected_path:
            return
        try:
            read_instruction_image(selected_path)
        except SimulationError as error:
            messagebox.showerror("Imagen no valida", str(error), parent=self.root)
            return

        image_path = Path(selected_path).resolve()
        self.custom_image_path = str(image_path)
        self.image_label.set(f"Externo: {image_path.name}")
        self._refresh_image_label()

    def _refresh_image_label(self, *_args: object) -> None:
        label = self.image_label.get()
        selected = (
            Path(self.custom_image_path).name
            if self.custom_image_path is not None
            else IMAGE_LABELS[label]
        )
        for panel in self.processors:
            panel.selected_image_label = f"{label} ({selected})"

    def _refresh_hazard_control(self, *_args: object) -> None:
        pipeline_selected = any(
            panel.model.get().startswith("pipeline_") for panel in self.processors
        )
        self.hazard_checkbox.configure(
            state="normal" if pipeline_selected else "disabled"
        )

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

        if (
            self.session_thread is not None
            and self.session_thread.is_alive()
            or not self.session_finalized
        ):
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
        self.run_id += 1
        run_id = self.run_id
        self.requests = queue.Queue()
        self.stop_event = threading.Event()
        self.session_started_at = time.perf_counter()
        self.session_models = model_keys
        self.session_image = (
            self.custom_image_path
            if self.custom_image_path is not None
            else IMAGE_LABELS[self.image_label.get()]
        )
        self.session_image_display = self.image_label.get()
        self.session_mode = self.mode.get()
        self.session_error = ""
        self.session_finalized = False
        self.session_ready = False
        self.pending_step = False
        self.active_hazards.clear()
        self.last_snapshot = None
        for key, label in METRIC_ROWS:
            self.metrics.item(key, values=(label, "--", "--"))
        self.pause()
        if self.clock_after_id is not None:
            self.root.after_cancel(self.clock_after_id)
        self.clock_after_id = self.root.after(200, self._refresh_elapsed_metrics)
        for panel in self.processors:
            panel.status.set("Preparando simulacion...")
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
            args=(
                run_id,
                model_keys,
                self.session_image,
                tools,
                self.requests,
                self.stop_event,
            ),
        )
        self.session_thread.start()

    def _session_worker(
        self,
        run_id: int,
        model_keys: tuple[str, str],
        image_name: str,
        tools: dict[str, str],
        requests: queue.Queue[int],
        stop_event: threading.Event,
    ) -> None:
        def emit(event: str, value: object) -> None:
            self.events.put((run_id, event, value))

        try:
            run_interactive_session(
                model_keys,
                image_name,
                tools,
                requests,
                stop_event,
                emit,
            )
        except (OSError, SimulationError) as error:
            emit("error", str(error))
        finally:
            emit("stopped", None)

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

    def _handle_snapshot(self, snapshot: SimulationSnapshot) -> None:
        self.last_snapshot = snapshot
        self._update_metrics(snapshot)
        previous_hazards = self.active_hazards
        current_hazards = {
            index
            for index, core in enumerate(snapshot.cores, start=1)
            if core.pipeline_model and core.hazard_active
        }
        new_hazards = current_hazards - previous_hazards
        self.active_hazards = current_hazards
        for index, (panel, core) in enumerate(
            zip(self.processors, snapshot.cores), start=1
        ):
            panel.update_snapshot(
                snapshot,
                core,
                panel.model.get(),
                index,
                panel.selected_image_label,
            )
        self.pending_step = False
        if self._both_halted():
            self.running = False
            if self.after_id is not None:
                self.root.after_cancel(self.after_id)
                self.after_id = None
            self.run_button.configure(state="disabled")
            self.pause_button.configure(state="disabled")
        elif self.running:
            if self.hazard_enabled.get() and new_hazards:
                self.running = False
                self.run_button.configure(state="normal")
                self.pause_button.configure(state="disabled")
                descriptions = ", ".join(
                    f"procesador {index} en ciclo {snapshot.cycle}"
                    for index in sorted(new_hazards)
                )
                for index, panel in enumerate(self.processors, start=1):
                    panel.status.set(
                        f"Pausa por hazard: {descriptions}"
                        if index in new_hazards
                        else "Pausado por hazard en el otro procesador"
                    )
            else:
                self._schedule_step()

    def _drain_events(self) -> None:
        while True:
            try:
                run_id, event, value = self.events.get_nowait()
            except queue.Empty:
                break
            if run_id != self.run_id:
                continue

            if event == "status":
                for panel in self.processors:
                    panel.status.set(str(value))
            elif event in ("ready", "snapshot"):
                self.session_ready = True
                self.step_button.configure(state="normal")
                self.stop_button.configure(state="normal")
                self._handle_snapshot(value)
                if event == "ready" and self.mode.get() != EXECUTION_MODES[0]:
                    self.run()
            elif event == "error":
                self.session_error = str(value)
                self.running = False
                for panel in self.processors:
                    panel.status.set(f"Error: {value}")
                self.step_button.configure(state="disabled")
                self.run_button.configure(state="disabled")
                self.pause_button.configure(state="disabled")
            elif event == "stopped":
                self._finalize_history()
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
        if self.clock_after_id is not None:
            self.root.after_cancel(self.clock_after_id)
            self.clock_after_id = None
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
