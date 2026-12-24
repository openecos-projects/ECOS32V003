package CPU_TEST.peripheral.Uart

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.lib.bus.amba3.apb.Apb3Config

object UartGen extends App {
  Sys.spinalConfig.generateVerilog(AxiLiteUart(0))
  Sys.spinalConfig.generateVerilog(AxiLite4Uart(0))
  Sys.spinalConfig.generateVerilog(Axi4Uart(0, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(Apb3Uart(0, Apb3Config(addressWidth = 8, dataWidth = 32)))
}
