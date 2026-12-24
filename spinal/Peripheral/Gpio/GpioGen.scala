package CPU_TEST.peripheral.Gpio

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.lib.bus.amba3.apb.Apb3Config

object GpioGen extends App {
  Sys.spinalConfig.generateVerilog(Axi4Gpio(0, 32, PeripheralConfig.Axi4Cfg))
  Sys.spinalConfig.generateVerilog(AxiLite4Gpio(0, 32))
  Sys.spinalConfig.generateVerilog(Apb3Gpio(0, 32, Apb3Config(addressWidth = 8, dataWidth = 32)))
  Sys.spinalConfig.generateVerilog(AxiLiteGpio(0, 32).setDefinitionName("AxiGpio"))
  Sys.spinalConfig.generateVerilog(AxiLite4Gpio(0x40000000, 16).setDefinitionName("AxiGpioIrq"))
  Sys.spinalConfig.generateVerilog(AxiLite4Gpio(0, 16, assumeSimultaneousAwW = false).setDefinitionName("AxiGpioFull"))
}
