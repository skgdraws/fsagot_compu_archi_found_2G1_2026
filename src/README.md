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

**Estado: nucleo multiciclo experimental y parcial; todavia no es un procesador
RV32GC conforme.**
`common/rv32c_decompressor.sv` expande las instrucciones C base de RV32GC
(incluidos FLD/FLW/FSD/FSW comprimidos) y marca codificaciones reservadas.
`common/rv32_instruction_decoder.sv` conecta esa expansion al decodificador
de 32 bits y proporciona la longitud de 2/4 bytes. Hay ejecucion parcial de A,
CSR/Zicsr y F/D en el nucleo multiciclo. No declarar compatibilidad RV32GC
completa hasta completar las instrucciones y excepciones pendientes y ejecutar
pruebas diferenciales.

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
- `common/rv32_csr_file.sv`: subconjunto de CSR de maquina, `fcsr` y contadores
  de simulacion; no implementa excepciones, interrupciones ni cambios de modo.
- `common/rv32_atomic_alu.sv`: operaciones AMO.W para un unico hart; LR/SC y
  reservas se resuelven localmente en el nucleo.
- `common/rv32_fp_unit_model.sv`: modelo de simulacion parcial para F/D basado
  en tipos reales del simulador; no es sintetizable ni bit-exacto IEEE-754.
- `multiciclo/rv32_multicycle_core.sv`: nucleo multiciclo con ejecucion parcial
  de RV32I/M/C, A, F/D y CSR, mas `FENCE`/`FENCE.I`. Las operaciones atomicas no
  tienen coherencia multiprocesador; el subconjunto FP y los CSR/traps tambien
  son incompletos.

`common/tb_rv32_common.sv` prueba los bancos, las cargas BIN/HEX, el fetch desde
una direccion con desplazamiento de dos bytes y las escrituras de memoria.
`common/tb_rv32_decoder_32.sv` prueba instrucciones enteras, FMA, LR.W y
rechazo de codificaciones reservadas. `common/tb_rv32c_decompressor.sv` prueba
instrucciones comprimidas enteras y FP, instrucciones ilegales y passthrough
de instrucciones de 32 bits. `common/tb_rv32_instruction_decoder.sv` verifica
la conexion entre fetch, C y el decodificador base.

`common/tb_rv32_csr_file.sv` prueba lectura/escritura CSR, CSRRSI, los registros
de solo lectura y direcciones no implementadas. `common/tb_rv32_fp_unit_model.sv`
y `common/tb_rv32_atomic_alu.sv` contienen pruebas unitarias parciales de esas
unidades. El test de nucleo `multiciclo/tb_rv32_multicycle_core.sv` requiere una
imagen HEX de prueba `multiciclo/rv32_core_test.hex` desde la raiz del repositorio.

Quedan pendientes la cobertura completa y conforme de F/D, A, CSR/Zicsr,
excepciones/traps privilegiados, instrucciones no implementadas y pruebas
diferenciales de ISA. Tampoco existen nucleos pipeline ni uniciclo. No considerar
la implementacion compatible con RV32GC completo.

Referencias:

- [RISC-V ISA: abreviatura G y conjunto RV32GC](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv-32-64g.html)
- [Green Card RV32I](https://ece552.wiscarch.org/downloads/RV32I-ref_card_rev1.pdf)
- [Spike: ISA y extensiones soportadas](https://github.com/riscv-software-src/riscv-isa-sim/blob/master/README.md)
- [Venus: simulador web](https://venus.cs61c.org/)
- [RARS: repositorio y documentacion de instrucciones](https://github.com/TheThirdOne/rars)
- [GNU objcopy: formato binario raw](https://sourceware.org/binutils/docs-2.40/binutils/objcopy.html)
