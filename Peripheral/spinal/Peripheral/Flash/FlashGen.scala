package CPU_TEST.peripheral.Flash

import CPU_TEST.SysConfig.Sys
import spinal.core._

object FlashGen extends App {
  val out = args.headOption.getOrElse("target/mpw/flash")
  for ((safe, isp, name) <- Seq((true, true, "safe"), (false, true, "default"), (true, false, "readonly"))) {
    Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(100 MHz),
      targetDirectory = s"$out/$name").generateVerilog(
      AxiFlash(0x20000000L, 1 << 24, withIsp = isp, safeXip = safe))
  }
}
