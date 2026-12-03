# Infraestructura RV32GC

## Imagen de instrucciones

`common/rv32_memory.sv` define memorias separadas de instrucciones y datos,
ambas de 64 KiB por defecto. Las imagenes BIN son binario raw little-endian. Las
imagenes HEX aceptadas contienen **un byte por token**; se permiten comentarios
`#`/`//` y directivas `@<direccion-hex>`. Para convertir entre ambos formatos:

```powershell
python src\tools\rv32_image.py bin2hex programa.bin programa.hex
python src\tools\rv32_image.py hex2bin programa.hex programa.bin
```

Godbolt muestra ensamblador, no una imagen ejecutable. Para obtener un BIN se
debe ensamblar/enlazar el codigo para `riscv32-unknown-elf` con `-march=rv32gc`
y `-mabi=ilp32d`, usando un linker script cuyo `.text` empiece en la direccion
de instrucciones esperada. Extrae solo `.text` con `llvm-objcopy -O binary -j
.text programa.elf programa.bin`; inicializa los datos por separado en la memoria
de datos. La memoria espera imagenes raw, no ELF. Las imagenes se cargan durante
simulacion; esto no implementa un cargador ELF ni un cargador hardware
sintetizable.

## Compatibilidad verificada

La Green Card es una referencia de codificacion, no un ensamblador ni un
simulador. Los formatos R/I/S/B/U/J y ejemplos comprobados (`ADDI`, `MUL`,
`SW`, `FLW`) concuerdan con los campos y valores inmediatos de la referencia.
La prueba local usa palabras de maquina, por ejemplo `ADDI x5,x0,-1 =
0xFFF00293`, `MUL x3,x1,x2 = 0x022081B3` y `SW x2,12(x1) = 0x0020A623`.
Esto valida esos casos, no todas las instrucciones de la tarjeta ni toda la ISA.

| Herramienta/referencia | Uso y compatibilidad actual |
| --- | --- |
| Green Card / especificacion RISC-V | Referencia para comparar formatos y codificaciones. Hay pruebas locales para un subconjunto RV32I/M/C y despacho/ejecucion parcial F/D/A/CSR. |
| Spike | Buena referencia de ejecucion RV32GC: su simulador declara soporte para RV32I, M, A, F, D, C, Zicsr y Zifencei. No consume directamente el HEX custom de este proyecto; usa programas en formato ejecutable. |
| Venus | Simulador/ensamblador didactico; sus entornos y formatos son propios. Util para contrastar ensamblado de ejemplos basicos, no valida por si solo C/A/F/D ni este formato de memoria. |
| RARS | Ensamblador/simulador didactico con pseudo-instrucciones y llamadas de entorno propias. Su ensamblado/ejecucion no equivale a cargar una imagen raw en esta memoria; comparar solo instrucciones y entorno compatibles. |
| BIN/HEX de este proyecto | BIN raw little-endian y HEX custom de un byte por token. No es ELF, Intel HEX ni el volcado hexadecimal de palabras de 32 bits usado por algunas herramientas. |

En este entorno no estan instalados Spike, Venus, RARS, QEMU ni un toolchain
RISC-V (`clang`/`llvm-objcopy` o GNU cross tools), asi que no se ejecuto una
comparacion externa diferencial. La simulacion local con Questa comprueba el
testbench SystemVerilog, no la conformidad completa de RV32GC.

**Estado: nucleos uniciclo, multiciclo y segmentados (forwarding y stalls)
experimentales con ejecucion parcial de RV32GC; no son implementaciones
conformes.**
`common/rv32c_decompressor.sv` expande las instrucciones C base de RV32GC
(incluidos FLD/FLW/FSD/FSW comprimidos) y marca codificaciones reservadas.
`common/rv32_instruction_decoder.sv` conecta esa expansion al decodificador
de 32 bits y proporciona la longitud de 2/4 bytes. Las pruebas locales cubren
las familias de instrucciones RV32F/D implementadas, AMO.W/LR.W/SC.W y las seis
operaciones CSR register/immediate de Zicsr. Esto no sustituye pruebas de
conformidad ni una comparacion diferencial.

## Modulos comunes y nucleos disponibles

- `common/rv32_register_file.sv`: 32 registros enteros, dos lecturas, una
  escritura y `x0` constante en cero.
- `common/rv32_fp_register_file.sv`: 32 registros de 64 bits, tres lecturas
  para instrucciones fused multiply-add y una escritura.
- `common/rv32_memory.sv`: memorias separadas byte-addressables; fetch de cuatro
  bytes desde cualquier direccion y escrituras de datos con byte-enable.
- `common/rv32_decoder_32.sv`: decodifica instrucciones enteras RV32I/RV32M y
  valida formatos de instrucciones F/D, A y system antes de despacharlas.
- `common/rv32c_decompressor.sv`: expande C a instrucciones RV32I/F/D de 32 bits.
- `common/rv32_instruction_decoder.sv`: integra descompresion y decodificacion
  e indica si la instruccion mide 2 o 4 bytes.
- `common/rv32_csr_file.sv`: CSR de maquina usados por este nucleo, `fcsr` y
  contadores; las seis operaciones Zicsr, flags sticky NV/DZ, entrada de trap
  sincrono a M-mode y retorno `MRET` tienen pruebas. No implementa interrupciones
  ni el ciclo privilegiado completo.
- `common/rv32_atomic_alu.sv`: todas las operaciones AMO.W, con LR.W/SC.W y
  reservas locales de un unico hart. No hay coherencia multiprocesador y los
  bits aq/rl no coordinan con otros agentes.
- `common/rv32_fp_unit_model.sv`: familias F/D de aritmetica, FMA, conversion,
  comparacion, sign-injection, minimo/maximo, clasificacion, movimiento y
  loads/stores. Es un modelo de simulacion, no sintetizable ni bit-exacto:
  emplea `real`/`shortreal`, no realiza FMA IEEE fusionada, solo aproxima
  redondeo (solo `FCVT.W[U].S/D` usa `rm/frm`; el resto usa el host) y modela
  parcialmente `fflags` (NV/DZ; OF/UF/NX no estan completos).
- `multiciclo/rv32_multicycle_core.sv`: nucleo multiciclo con ejecucion parcial
  de RV32I/M/C, A, F/D y CSR, mas `FENCE`/`FENCE.I`. Las operaciones atomicas no
  tienen coherencia multiprocesador; traps sincronos de excepcion y `MRET` se
  soportan de forma parcial. El subconjunto FP y el entorno privilegiado siguen
  incompletos.
- `uniciclo/rv32_single_cycle_control.sv`: unidad de control combinacional para
  seleccion de operandos, flujo de PC, accesos a memoria y clases de operacion.
- `uniciclo/rv32_single_cycle_core.sv`: datapath combinacional RV32I/M/C con
  ejecucion parcial de A, F/D y CSR; cada instruccion se completa en un ciclo
  de reloj. Comparte ALU, memorias, bancos, decodificador y modelos de extension.
  Los accesos de memoria son combinacionales y la FPU es solo para simulacion.
- `segmentado/rv32_pipeline_fwd_core.sv`: nucleo segmentado de 5 etapas
  (`IF`, `ID`, `EX`, `MEM`, `WB`) con unidad de adelantamiento (*forwarding*)
  desde `EX/MEM` y `MEM/WB` hacia `EX`, deteccion de dependencias *load-use*
  mediante *stall*, *flush* por saltos tomados y observabilidad de etapas,
  riesgos y bloques activos.
- `segmentado/rv32_pipeline_stall_core.sv`: variante segmentada de 5 etapas que
  resuelve riesgos de datos deteniendo el flujo (*stalls* e insercion de
  burbujas) sin rutas de *forwarding*, con observabilidad completa por etapa.

## Pruebas disponibles (`src/tb/`)

- `tb/tb_rv32_common.sv`: prueba los bancos de registros, cargas BIN/HEX, fetch
  desalineado de dos bytes y escrituras de memoria.
- `tb/tb_rv32_decoder_32.sv`: prueba instrucciones enteras, FMA, LR.W y rechazo
  de codificaciones reservadas.
- `tb/tb_rv32c_decompressor.sv`: prueba instrucciones comprimidas enteras y FP,
  instrucciones ilegales y passthrough de instrucciones de 32 bits.
- `tb/tb_rv32_instruction_decoder.sv`: verifica la conexion entre fetch, C y el
  decodificador base.
- `tb/tb_rv32_csr_file.sv`: verifica las seis operaciones CSR, semantica de
  lectura/escritura, `fflags` sticky, CSR read-only y direccionamiento.
- `tb/tb_rv32_fp_unit_model.sv`: ejercita las familias F/D, conversiones,
  redondeos implementados, NaN boxing y casos comunes NV/DZ.
- `tb/tb_rv32_atomic_alu.sv`: cubre todas las operaciones AMO.W; el test
  integrado comprueba LR/SC exitoso y fallido.
- `tb/tb_rv32_multicycle_core.sv`: verifica conversiones S/D, FADD/FADD.D,
  FLW/FSW/FLD/FSD y propagacion de DZ a `fflags` usando `src/tb/rv32_core_test.hex`.
- `tb/tb_rv32_single_cycle_core.sv`: ejecuta `src/tb/rv32_core_test.hex`,
  comprueba resultados enteros/FP/CSR y atomicos, y verifica traps por
  instruccion ilegal, acceso desalineado y saltos usando las imagenes en `src/tb/`.
- `tb/tb_rv32_multicycle_trap.sv`: verifica el trap ECALL, lectura de
  `mcause`/`mepc`, restauracion mediante `MRET`, y traps por instruccion ilegal,
  acceso desalineado y acceso fuera de rango sin escritura parcial de memoria.
- `tb/tb_rv32_pipelined_core.sv`: compara ambos nucleos segmentados
  (`rv32_pipeline_fwd_core` vs `rv32_pipeline_stall_core`) frente a
  `src/tb/hazards_test.hex`, ejecuta la suite `src/tb/rv32_core_test.hex` y
  valida traps precisos y saltos.

Queda pendiente la conformidad completa de F/D (FMA fusionada, todos los modos
de redondeo y excepciones IEEE-754), el entorno privilegiado, interrupciones y
cobertura completa de CSR, coherencia/ordenamiento multiprocesador de A y pruebas
diferenciales de ISA. Los nucleos uniciclo y segmentados usan
memorias combinacionales en lectura, lo que no corresponde directamente a bloques
BRAM sincronicos de la mayoria de FPGA. No considerar estas implementaciones
compatibles con RV32GC completo.

Referencias:

- [RISC-V ISA: abreviatura G y conjunto RV32GC](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html)
- [Green Card RV32I](https://ece552.wiscarch.org/downloads/RV32I-ref_card_rev1.pdf)
- [Spike: ISA y extensiones soportadas](https://github.com/riscv-software-src/riscv-isa-sim/blob/master/README.md)
- [Venus: simulador web](https://venus.cs61c.org/)
- [RARS: repositorio y documentacion de instrucciones](https://github.com/TheThirdOne/rars)
- [GNU objcopy: formato binario raw](https://sourceware.org/binutils/docs-2.40/binutils/objcopy.html)

## Interfaz grafica

Ejecuta `python src\tools\processor_gui.py` desde la raiz para abrir la interfaz
Tkinter. Requiere Questa (`vlib`, `vlog` y `vsim` disponibles en `PATH`). La
interfaz permite seleccionar cualquiera de los cuatro modelos disponibles
(`Uniciclo`, `Multiciclo`, `Pipeline (Forwarding)` y `Pipeline (Stalls)`) en
cada uno de los dos paneles comparativos, elegir una imagen `.hex` de `src/tb/`
(por ejemplo `rv32_core_test.hex` o `hazards_test.hex`) o cargar un archivo
externo BIN raw / HEX de bytes desde **Cargar BIN/HEX...**. La memoria de
instrucciones admite hasta 64 KiB; los HEX deben contener un byte por token.

Permite observar ciclo, tiempo simulado (10 ns por ciclo), PC, instruccion activa,
registros enteros/FP y los 256 bytes de memoria de datos. En los modelos
segmentados, la pestana **Instruccion / pipeline** muestra el estado de las
cinco etapas (`IF`, `ID`, `EX`, `MEM`, `WB`), detecta burbujas cuando
`stage_valid` es `0`, visualiza las rutas de *forwarding* activas y los bloques
funcionales en uso. Incluye avance de un ciclo, ejecucion a ritmo configurable,
ejecucion continua y la opcion **Pausar ante hazard** para detener la simulacion
automaticamente cuando se produce un *stall* o un *flush*.

La pestana **Ejecucion** compara por procesador los ciclos ejecutados, tiempo
simulado, instrucciones retiradas, CPI y ciclos con *stall*/*flush*. La pestana
**Historial** conserva las 10 ejecuciones pareadas mas recientes (hasta 20
resultados individuales), incluyendo modelo, imagen y estado de cada corrida.
Tambien se guardan las metricas parciales si una ejecucion se detiene o falla.

Para programas C compilados en Compiler Explorer (GodBolt) con RISC-V
`rv32gc`, la GUI no carga el ensamblador `.s` ni el ELF directamente: extrae
una imagen BIN raw del segmento `.text` y cargala con **Cargar BIN/HEX...**.
El procedimiento de ensamblado/enlace y la configuración de dirección inicial
se describen en **Imagen de instrucciones**.