package CPU_TEST.Soc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Dma.DmaController
import CPU_TEST.peripheral.Mux.AxiLite4Mux
import CPU_TEST.peripheral.Rcc.AxiLite4Rcc
import spinal.core._

object ExpansionRegression extends App {
  for (pins <- Seq(1,8,15,16,17,32,37)) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency=FixedFrequency(100 MHz),
      targetDirectory=s"target/expansion/pins$pins").generateVerilog(
      AxiLite4Mux(0,Resources.mux(pins,expanded=false)))
  }
  for (mhz <- Seq(50,80,100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency=FixedFrequency(mhz MHz),
      targetDirectory=s"target/expansion/$mhz")
    cfg.generateVerilog(AxiLite4Rcc(gateCount=Resources.gateCapacity))
    cfg.generateVerilog(DmaController(expanded=true))
    cfg.generateVerilog(AxiLite4Mux(0,Resources.mux(40,expanded=true)))
    cfg.generateVerilog(IrqGroups())
    cfg.generateVerilog(CPU_TEST.peripheral.Event.AxiLite4Event(expanded=true, withExti=true))
  }
}
