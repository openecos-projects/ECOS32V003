package CPU_TEST.peripheral.Spi

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.lib.bus.amba3.apb.Apb3Config

object SpiGen extends App {
  Sys.spinalConfig.generateVerilog(Axi4Spi(0, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(AxiLite4Spi(0))
  Sys.spinalConfig.generateVerilog(Apb3Spi(0, Apb3Config(addressWidth = 8, dataWidth = 32)))
  Sys.spinalConfig.generateVerilog(AxiLite4Spi(0).setDefinitionName("AxiLiteSpi"))
}
