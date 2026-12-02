#!/usr/bin/env python3
"""Interfaz Tkinter para observar y ejecutar dos nucleos RV32."""

from __future__ import annotations

import queue
import shutil
import threading
import tkinter as tk
from tkinter import messagebox, scrolledtext, ttk

from rv32_gui_sim import (
    CoreSnapshot,
    SimulationError,
    SimulationSnapshot,
    run_interactive_session,
)


MODEL_CHOICES = (
    ("uniciclo", "Uniciclo", True),
    ("multiciclo", "Multiciclo", True),
    ("pipeline", "Pipeline (no implementado)", False),
    ("modelo_4", "Modelo 4 (no definido)", False),
)
MODEL_LABELS = {choice[0]: choice[1] for choice in MODEL_CHOICES}
EXECUTION_MODES = ("Paso a paso", "Ritmo configurable", "Ejecucion completa")
IMAGE_LABEL = "src/tb/rv32_core_test.hex"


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
        self.tabs.add(pipeline_tab, text="Instruccion / pipeline")

        for row, variable in enumerate(
            (self.pc, self.instruction, self.stage, self.retired, self.trap)
        ):
            ttk.Label(
                state_tab, textvariable=variable, font=("Consolas", 10)
            ).grid(row=row, column=0, sticky="w", pady=3)
        ttk.Label(
            state_tab,
            text=f"Imagen de instrucciones: {IMAGE_LABEL}",
            font=("Consolas", 9),
            wraplength=410,
        ).grid(row=5, column=0, sticky="w", pady=(10, 0))

        self.registers = self._text_view(registers_tab)
        self.memory = self._text_view(memory_tab)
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
            f"Imagen: {IMAGE_LABEL}\n"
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
        self.root.minsize(1000, 680)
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

        ttk.Label(controls, text="Ciclos por segundo:").grid(
            row=0, column=2, sticky="w"
        )
        self.rate = tk.StringVar(value="10")
        self.rate_spinbox = ttk.Spinbox(
            controls, from_=1, to=200, textvariable=self.rate, width=6
        )
        self.rate_spinbox.grid(row=0, column=3, padx=(5, 12), sticky="w")

        self.start_button = ttk.Button(
            controls, text="Iniciar / reiniciar", command=self.start
        )
        self.start_button.grid(row=0, column=4, padx=3)
        self.step_button = ttk.Button(
            controls, text="Paso (1 ciclo)", command=self.step, state="disabled"
        )
        self.step_button.grid(row=0, column=5, padx=3)
        self.run_button = ttk.Button(
            controls, text="Ejecutar / continuar", command=self.run, state="disabled"
        )
        self.run_button.grid(row=0, column=6, padx=3)
        self.pause_button = ttk.Button(
            controls, text="Pausar", command=self.pause, state="disabled"
        )
        self.pause_button.grid(row=0, column=7, padx=3)
        self.stop_button = ttk.Button(
            controls, text="Detener sesion", command=self.stop, state="disabled"
        )
        self.stop_button.grid(row=0, column=8, padx=3)
        controls.columnconfigure(9, weight=1)

        self.hazard_enabled = tk.BooleanVar(value=False)
        self.hazard_checkbox = ttk.Checkbutton(
            controls,
            text="Pausar ante hazard",
            variable=self.hazard_enabled,
            state="disabled",
        )
        self.hazard_checkbox.grid(row=1, column=0, columnspan=2, sticky="w", pady=(7, 0))
        ttk.Label(
            controls,
            text="No disponible: los nucleos actuales no exponen deteccion de hazards.",
            foreground="#8a3b12",
        ).grid(row=1, column=2, columnspan=7, sticky="w", pady=(7, 0))

        panel_frame = ttk.Frame(container)
        panel_frame.pack(fill="both", expand=True)
        self.processors = (
            ProcessorPanel(panel_frame, "Procesador 1", "uniciclo"),
            ProcessorPanel(panel_frame, "Procesador 2", "multiciclo"),
        )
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
        self.root.after(100, self._drain_events)
        self._mode_changed()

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
        self.events = queue.Queue()
        self.requests = queue.Queue()
        self.stop_event = threading.Event()
        self.session_ready = False
        self.pending_step = False
        self.last_snapshot = None
        self.pause()
        for panel in self.processors:
            panel.status.set("Preparando simulacion...")
        self.start_button.configure(state="disabled")
        self.step_button.configure(state="disabled")
        self.run_button.configure(state="disabled")
        self.pause_button.configure(state="disabled")
        self.stop_button.configure(state="normal")
        for panel in self.processors:
            panel.selector.configure(state="disabled")
        self.session_thread = threading.Thread(
            target=self._session_worker,
            args=(model_keys, tools, self.requests, self.stop_event),
        )
        self.session_thread.start()

    def _session_worker(
        self,
        model_keys: tuple[str, str],
        tools: dict[str, str],
        requests: queue.Queue[int],
        stop_event: threading.Event,
    ) -> None:
        try:
            run_interactive_session(
                model_keys,
                tools,
                requests,
                stop_event,
                lambda event, value: self.events.put((event, value)),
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
        for index, (panel, core) in enumerate(
            zip(self.processors, snapshot.cores), start=1
        ):
            panel.update_snapshot(snapshot, core, panel.model.get(), index)
        self.pending_step = False
        if self._both_halted():
            self.running = False
            if self.after_id is not None:
                self.root.after_cancel(self.after_id)
                self.after_id = None
            self.run_button.configure(state="disabled")
            self.pause_button.configure(state="disabled")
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
                self._handle_snapshot(value)
                if event == "ready" and self.mode.get() != EXECUTION_MODES[0]:
                    self.run()
            elif event == "error":
                self.running = False
                for panel in self.processors:
                    panel.status.set(f"Error: {value}")
                self.step_button.configure(state="disabled")
                self.run_button.configure(state="disabled")
                self.pause_button.configure(state="disabled")
            elif event == "stopped":
                self.session_ready = False
                self.pending_step = False
                self.running = False
                self.start_button.configure(state="normal")
                self.step_button.configure(state="disabled")
                self.run_button.configure(state="disabled")
                self.pause_button.configure(state="disabled")
                self.stop_button.configure(state="disabled")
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
