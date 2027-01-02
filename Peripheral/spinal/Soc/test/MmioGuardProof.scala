package CPU_TEST.Soc

import CPU_TEST.SysConfig.Sys
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axi.Axi4

// A symbolic page selects the same comparison used by each RCC leaf.
case class MmioGuardProbe() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val up = slave(Axi4(SystemMap.target))
    val down = master(Axi4(SystemMap.target))
    val reboot = in Bool()
    val page = in UInt(6 bits)
    val busy, hit = out Bool()
  }
  val guard = new MmioGuard(io.up, io.reboot)
  guard.bus >> io.down
  io.busy := guard.busy
  io.hit := guard.access(io.page)
}

object GenerateMmioGuardProof extends App {
  Sys.spinalConfig.copy(targetDirectory = "target/mmio-guard").generateVerilog(MmioGuardProbe())
}
