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

**Estado: nucleos uniciclo, multiciclo y dos variantes segmentadas
experimentales con ejecucion parcial de RV32GC; no son implementaciones
conformes.**
`common/rv32c_decompressor.sv` expande las instrucciones C base de RV32GC
(incluidos FLD/FLW/FSD/FSW comprimidos) y marca codificaciones reservadas.
`common/rv32_instruction_decoder.sv` conecta esa expansion al decodificador
de 32 bits y proporciona la longitud de 2/4 bytes. Las pruebas locales cubren
las familias de instrucciones RV32F/D implementadas, AMO.W/LR.W/SC.W y las seis
operaciones CSR register/immediate de Zicsr. Esto no sustituye pruebas de
conformidad ni una comparacion diferencial.

## Modulos comunes disponibles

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
- `segmentado/rv32_pipeline_stall_core.sv`: nucleo segmentado IF/ID/EX/MEM/WB
  que resuelve dependencias de datos deteniendo el pipeline. Expone PCs e
  instrucciones de las cinco etapas, validez, stall y flush.
- `segmentado/rv32_pipeline_fwd_core.sv`: variante segmentada con forwarding y
  stall para resultados tardios; expone las mismas etapas, hazards, flush y
  selectores de forwarding.
- `uniciclo/rv32_single_cycle_control.sv`: unidad de control combinacional para
  seleccion de operandos, flujo de PC, accesos a memoria y clases de operacion.
- `uniciclo/rv32_single_cycle_core.sv`: datapath combinacional RV32I/M/C con
  ejecucion parcial de A, F/D y CSR; cada instruccion se completa en un ciclo
  de reloj. Comparte ALU, memorias, bancos, decodificador y modelos de extension.
  Los accesos de memoria son combinacionales y la FPU es solo para simulacion.

`common/tb_rv32_common.sv` prueba los bancos, las cargas BIN/HEX, el fetch desde
una direccion con desplazamiento de dos bytes y las escrituras de memoria.
`common/tb_rv32_decoder_32.sv` prueba instrucciones enteras, FMA, LR.W y
rechazo de codificaciones reservadas. `common/tb_rv32c_decompressor.sv` prueba
instrucciones comprimidas enteras y FP, instrucciones ilegales y passthrough
de instrucciones de 32 bits. `common/tb_rv32_instruction_decoder.sv` verifica
la conexion entre fetch, C y el decodificador base.

`common/tb_rv32_csr_file.sv` verifica las seis operaciones CSR, la semantica de
lectura/escritura, `fflags` sticky, CSR read-only y direccionamiento.
`common/tb_rv32_fp_unit_model.sv` ejercita las familias F/D, conversiones,
redondeos implementados, NaN boxing y casos comunes NV/DZ.
`common/tb_rv32_atomic_alu.sv` cubre todas las operaciones AMO.W; el test
integrado comprueba LR/SC exitoso y fallido. `multiciclo/tb_rv32_multicycle_core.sv`
verifica conversiones S/D, FADD/FADD.D, FLW/FSW/FLD/FSD y propagacion de DZ a
`fflags`, usando la imagen `multiciclo/rv32_core_test.hex` desde la raiz.
`uniciclo/tb_rv32_single_cycle_core.sv` ejecuta la misma imagen, comprueba los
resultados enteros/FP/CSR y atomicos, y verifica traps por instruccion ilegal y
acceso desalineado; sus imagenes auxiliares estan en `uniciclo/`.
`multiciclo/tb_rv32_multicycle_trap.sv` verifica el trap ECALL, lectura de
`mcause`/`mepc`, restauracion mediante `MRET`, y traps por instruccion ilegal,
acceso desalineado y acceso fuera de rango sin escritura parcial de memoria.
`tb/tb_rv32_pipelined_core.sv` compara stalls y forwarding con
`hazards_test.hex`, y verifica resultados RV32GC, traps y saltos.

Queda pendiente la conformidad completa de F/D (FMA fusionada, todos los modos
de redondeo y excepciones IEEE-754), el entorno privilegiado, interrupciones y
cobertura completa de CSR, coherencia/ordenamiento multiprocesador de A y pruebas
diferenciales de ISA. El nucleo uniciclo usa
memorias combinacionales, lo que no corresponde a bloques BRAM sincronicos de
la mayoria de FPGA. Las variantes segmentadas y los otros nucleos no deben
considerarse compatibles con RV32GC completo.

Referencias:

- [RISC-V ISA: abreviatura G y conjunto RV32GC](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html)
- [Green Card RV32I](https://ece552.wiscarch.org/downloads/RV32I-ref_card_rev1.pdf)
- [Spike: ISA y extensiones soportadas](https://github.com/riscv-software-src/riscv-isa-sim/blob/master/README.md)
- [Venus: simulador web](https://venus.cs61c.org/)
- [RARS: repositorio y documentacion de instrucciones](https://github.com/TheThirdOne/rars)
- [GNU objcopy: formato binario raw](https://sourceware.org/binutils/docs-2.40/binutils/objcopy.html)

## Interfaz grafica

Ejecuta `python src\tools\processor_gui.py` desde la raiz para abrir la interfaz
Tkinter. Requiere Questa (`vlib`, `vlog` y `vsim` disponibles en `PATH`). Cada
panel puede ejecutar uniciclo, multiciclo, pipeline con stalls o pipeline con
forwarding. Se observan ciclo, tiempo simulado, PC, registros enteros/FP y los
256 bytes de memoria de datos. Para los dos pipelines, la pestana correspondiente
muestra en su estado del pipeline una fila para IF, ID, EX, MEM y WB, con validez,
PC e instruccion; tambien se muestran stall, hazards, flush y forwarding. Las
etapas se presentan como estado, no como metricas numericas.

Los modos disponibles son paso a paso, ritmo configurable y ejecucion continua
con pausa manual. En los pipelines, "Pausar ante hazard" detiene la ejecucion
continua en cada nuevo evento de hazard de datos; se puede reanudar con
"Ejecutar / continuar". Se puede elegir entre `rv32_core_test.hex` y
`hazards_test.hex` para cargar la suite general o provocar riesgos de datos.
Tambien se puede cargar un programa compilado externamente desde un archivo
`.bin` raw o un `.hex` de bytes (un byte hexadecimal por token), de hasta 64 KiB.
Para probar C con Godbolt, usa Clang RISC-V con `-march=rv32gc -mabi=ilp32d
-ffreestanding -nostdlib`; Godbolt muestra ensamblador, que debe ensamblarse y
enlazarse en la direccion 0 antes de extraer `.text` a BIN. Conviene terminar
`_start` con `ebreak`. La GUI no carga ELF, no inicializa `.data`/`.bss` ni libc,
y no envia el codigo fuente a servicios externos. El tiempo simulado avanza 10 ns
por ciclo del GUI. La pestaña de ejecución compara ciclos, instrucciones
retiradas, IPC, CPI y tiempos simulado y real de ambos procesadores. La pestaña
Historial conserva las diez ejecuciones más recientes (dos filas por ejecución,
hasta 20 resultados) mientras la interfaz permanece abierta.
