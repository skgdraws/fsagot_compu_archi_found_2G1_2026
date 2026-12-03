// Memorias separadas de instrucciones y datos, byte-addressables y little-endian.
// Las imagenes BIN son binario raw; las HEX contienen un byte hexadecimal por
// token (por ejemplo, una linea "13" inicializa un byte con 8'h13).
// La carga con archivos es para simulacion/inicializacion de FPGA; $fread no
// es sintetizable como logica de carga en un ASIC.
module rv32_memory #(
    parameter integer IMEM_BYTES = 65536,
    parameter integer DMEM_BYTES = 65536,
    parameter IMEM_INIT_FILE = "",
    parameter IMEM_INIT_FORMAT = "HEX",
    parameter DMEM_INIT_FILE = "",
    parameter DMEM_INIT_FORMAT = "HEX"
) (
    input  logic        clk,
    input  logic [31:0] instruction_address,
    output logic [31:0] instruction_data,
    input  logic [31:0] data_address,
    output logic [63:0] data_read,
    input  logic        data_write_enable,
    input  logic [7:0]  data_write_strobe,
    input  logic [63:0] data_write
);

    logic [7:0] instruction_memory [0:IMEM_BYTES-1];
    logic [7:0] data_memory [0:DMEM_BYTES-1];
    integer imem_index;
    integer dmem_index;
    integer imem_file_handle;
    integer dmem_file_handle;
    integer imem_bytes_read;
    integer dmem_bytes_read;
    integer imem_file_byte;
    integer dmem_file_byte;

    initial begin
        for (imem_index = 0; imem_index < IMEM_BYTES; imem_index = imem_index + 1)
            instruction_memory[imem_index] = 8'b0;

        if (IMEM_INIT_FILE != "") begin
            if (IMEM_INIT_FORMAT == "HEX") begin
                $readmemh(IMEM_INIT_FILE, instruction_memory);
            end else if (IMEM_INIT_FORMAT == "BIN") begin
                imem_file_handle = $fopen(IMEM_INIT_FILE, "rb");
                if (imem_file_handle == 0)
                    $fatal(1, "No se pudo abrir la imagen BIN de instrucciones: %s",
                           IMEM_INIT_FILE);
                imem_bytes_read = $fread(instruction_memory, imem_file_handle);
                imem_file_byte = $fgetc(imem_file_handle);
                $fclose(imem_file_handle);
                if (imem_file_byte != -1)
                    $fatal(1, "La imagen BIN excede IMEM_BYTES (%0d)",
                           IMEM_BYTES);
            end else begin
                $fatal(1, "Formato de imagen de instrucciones invalido: %s",
                       IMEM_INIT_FORMAT);
            end
        end
    end

    initial begin
        for (dmem_index = 0; dmem_index < DMEM_BYTES; dmem_index = dmem_index + 1)
            data_memory[dmem_index] = 8'b0;

        if (DMEM_INIT_FILE != "") begin
            if (DMEM_INIT_FORMAT == "HEX") begin
                $readmemh(DMEM_INIT_FILE, data_memory);
            end else if (DMEM_INIT_FORMAT == "BIN") begin
                dmem_file_handle = $fopen(DMEM_INIT_FILE, "rb");
                if (dmem_file_handle == 0)
                    $fatal(1, "No se pudo abrir la imagen BIN de datos: %s",
                           DMEM_INIT_FILE);
                dmem_bytes_read = $fread(data_memory, dmem_file_handle);
                dmem_file_byte = $fgetc(dmem_file_handle);
                $fclose(dmem_file_handle);
                if (dmem_file_byte != -1)
                    $fatal(1, "La imagen BIN excede DMEM_BYTES (%0d)",
                           DMEM_BYTES);
            end else begin
                $fatal(1, "Formato de imagen de datos invalido: %s",
                       DMEM_INIT_FORMAT);
            end
        end
    end

    // La salida presenta cuatro bytes consecutivos desde PC, incluso si PC[1:0]
    // es 2'b10; esto permite que el fetch de instrucciones C ensamble palabras.
    always_comb begin
        instruction_data = 32'b0;
        for (integer byte_index = 0; byte_index < 4; byte_index = byte_index + 1) begin
            if ((instruction_address < IMEM_BYTES) &&
                (byte_index < IMEM_BYTES - instruction_address))
                instruction_data[byte_index*8 +: 8] =
                    instruction_memory[instruction_address + byte_index];
        end
    end

    // Lee ocho bytes desde la direccion; el core selecciona ancho y extension.
    always_comb begin
        data_read = 64'b0;
        for (integer byte_index = 0; byte_index < 8; byte_index = byte_index + 1) begin
            if ((data_address < DMEM_BYTES) &&
                (byte_index < DMEM_BYTES - data_address))
                data_read[byte_index*8 +: 8] =
                    data_memory[data_address + byte_index];
        end
    end

    // Las escrituras byte-enable permiten stores de 8, 16, 32 o 64 bits.
    always @(posedge clk) begin
        if (data_write_enable) begin
            for (integer byte_index = 0; byte_index < 8; byte_index = byte_index + 1) begin
                if (data_write_strobe[byte_index] &&
                    (data_address < DMEM_BYTES) &&
                    (byte_index < DMEM_BYTES - data_address))
                    data_memory[data_address + byte_index] <=
                        data_write[byte_index*8 +: 8];
            end
        end
    end

endmodule
