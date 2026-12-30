package CPU_TEST.Soc

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.Crc.AxiLite4Crc
import CPU_TEST.peripheral.Dma.DmaController
import CPU_TEST.peripheral.Event.AxiLite4Event
import CPU_TEST.peripheral.Rcc.AxiLite4Rcc
import spinal.core._

/** Generate a separate RTL view for every regression frequency. */
object SystemRegression extends App {
  require(args.length == 1)
  for (mhz <- Seq(50, 80, 100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"target/${args(0)}/$mhz")
    args(0) match {
      case "crc" => cfg.generateVerilog(AxiLite4Crc())
      case "event" => cfg.generateVerilog(AxiLite4Event())
      case "dma" => cfg.generateVerilog(DmaController())
      case "rcc" => cfg.generateVerilog(AxiLite4Rcc())
      case other => sys.error(s"Unknown regression target $other")
    }
  }
}
