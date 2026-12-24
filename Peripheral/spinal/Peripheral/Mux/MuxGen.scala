package CPU_TEST.peripheral.Mux

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.lib.bus.amba3.apb.Apb3Config

object MuxGen extends App {
  Sys.spinalConfig.generateVerilog(Axi4Mux(0, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(AxiLite4Mux(0))
  Sys.spinalConfig.generateVerilog(Apb3Mux(0, Apb3Config(addressWidth = 12, dataWidth = 32)))
  Sys.spinalConfig.generateVerilog(AxiLiteMux(0, 17))
}
