package CPU_TEST.Soc

import spinal.core._
import spinal.lib.bus.amba4.axi.Axi4

/** Track MMIO from the crossbar, before any address or response buffering.
  * SystemFabric allows one transaction per direction per initiator. The
  * target ID distinguishes CPU and DMA, and bursts stay in one 4 KiB page.
  */
class MmioGuard(upstream: Axi4, reboot: Bool) extends Area {
  val bus = Axi4(upstream.config)
  bus.ar << upstream.ar.haltWhen(reboot)
  bus.aw << upstream.aw.haltWhen(reboot)
  // A split write whose address was accepted still needs its data and B.
  bus.w << upstream.w
  upstream.r << bus.r
  upstream.b << bus.b

  private val slots = for (id <- 0 until (1 << bus.config.idWidth)) yield new Area {
    val reading, writing = RegInit(False)
    val startRead = bus.ar.fire && bus.ar.id === id
    val startWrite = bus.aw.fire && bus.aw.id === id
    val readPage = RegNextWhen(bus.ar.addr(17 downto 12), startRead)
    val writePage = RegNextWhen(bus.aw.addr(17 downto 12), startWrite)
    when(bus.r.fire && bus.r.last && bus.r.id === id) { reading := False }
    when(bus.b.fire && bus.b.id === id) { writing := False }
    when(startRead) { reading := True }
    when(startWrite) { writing := True }
  }
  val busy = slots.map(s => s.reading || s.writing).reduce(_ || _)

  def access(page: UInt): Bool = {
    val pending = slots.map(s => (s.reading && s.readPage === page) ||
      (s.writing && s.writePage === page)).reduce(_ || _)
    pending || (bus.ar.valid && bus.ar.addr(17 downto 12) === page) ||
      (bus.aw.valid && bus.aw.addr(17 downto 12) === page)
  }
}
