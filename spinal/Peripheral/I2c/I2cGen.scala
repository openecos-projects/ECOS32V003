package CPU_TEST.peripheral.I2c

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.lib.bus.amba3.apb.Apb3Config

object I2cGen extends App {
  Sys.spinalConfig.generateVerilog(Axi4I2c(0, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(AxiLite4I2c(0))
  Sys.spinalConfig.generateVerilog(Apb3I2c(0, Apb3Config(addressWidth = 8, dataWidth = 32)))
  // 保留固件仿真和 cocotb 使用的顶层名。
  Sys.spinalConfig.generateVerilog(AxiLite4I2c(0).setDefinitionName("AxiLiteI2c"))
}
