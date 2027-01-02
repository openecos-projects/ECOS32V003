package CPU_TEST.BlackBox

import spinal.core._
import spinal.lib.bus.amba4.axi.Axi4

/** Port names match rtl/darch_cpu_flat.sv. The native CPU resets synchronously high. */
case class Ecos32Core() extends BlackBox {
  setBlackBoxName("darch_cpu_flat")
  noIoPrefix()

  val io = new Bundle {
    val clock = in Bool()
    val reset = in Bool()
    val clint_sip = in Bool()
    val clint_tip = in Bool()
    val plic_eip = in Bool()

    val axi_arid = out UInt(4 bits)
    val axi_arvalid = out Bool()
    val axi_arready = in Bool()
    val axi_araddr = out UInt(32 bits)
    val axi_arsize = out UInt(3 bits)
    val axi_arlen = out UInt(8 bits)
    val axi_arburst = out UInt(2 bits)

    val axi_rready = out Bool()
    val axi_rvalid = in Bool()
    val axi_rid = in UInt(4 bits)
    val axi_rdata = in Bits(32 bits)
    val axi_rresp = in Bits(2 bits)
    val axi_rlast = in Bool()

    val axi_awid = out UInt(4 bits)
    val axi_awvalid = out Bool()
    val axi_awready = in Bool()
    val axi_awaddr = out UInt(32 bits)
    val axi_awsize = out UInt(3 bits)
    val axi_awlen = out UInt(8 bits)
    val axi_awburst = out UInt(2 bits)

    val axi_wvalid = out Bool()
    val axi_wready = in Bool()
    val axi_wdata = out Bits(32 bits)
    val axi_wstrb = out Bits(4 bits)
    val axi_wlast = out Bool()

    val axi_bready = out Bool()
    val axi_bvalid = in Bool()
    val axi_bid = in UInt(4 bits)
    val axi_bresp = in Bits(2 bits)
  }

  mapClockDomain(clock = io.clock, reset = io.reset, resetActiveLevel = HIGH)

  // Darch issues only ID 0. The crossbar uses the target-side ID for the initiator.
  def connect(bus: Axi4, bootRom: Bool): Unit = {
    def mapped(addr: UInt): UInt = Mux(bootRom && addr(31 downto 12) === 0x20000,
      U(CPU_TEST.Soc.SystemMap.bootRom.base >> 12, 20 bits) @@ addr(11 downto 0), addr)
    bus.ar.valid := io.axi_arvalid
    if (bus.config.idWidth > 0) bus.ar.id := io.axi_arid.resized
    bus.ar.addr := mapped(io.axi_araddr)
    bus.ar.size := io.axi_arsize
    bus.ar.len := io.axi_arlen
    bus.ar.burst := io.axi_arburst.asBits
    io.axi_arready := bus.ar.ready
    io.axi_rvalid := bus.r.valid
    io.axi_rid := (if (bus.config.idWidth == 0) U(0, 4 bits) else bus.r.id.resize(4))
    io.axi_rdata := bus.r.data
    io.axi_rresp := bus.r.resp
    io.axi_rlast := bus.r.last
    bus.r.ready := io.axi_rready

    bus.aw.valid := io.axi_awvalid
    if (bus.config.idWidth > 0) bus.aw.id := io.axi_awid.resized
    bus.aw.addr := mapped(io.axi_awaddr)
    bus.aw.size := io.axi_awsize
    bus.aw.len := io.axi_awlen
    bus.aw.burst := io.axi_awburst.asBits
    io.axi_awready := bus.aw.ready
    bus.w.valid := io.axi_wvalid
    bus.w.data := io.axi_wdata
    bus.w.strb := io.axi_wstrb
    bus.w.last := io.axi_wlast
    io.axi_wready := bus.w.ready
    io.axi_bvalid := bus.b.valid
    io.axi_bid := (if (bus.config.idWidth == 0) U(0, 4 bits) else bus.b.id.resize(4))
    io.axi_bresp := bus.b.resp
    bus.b.ready := io.axi_bready
  }
}
