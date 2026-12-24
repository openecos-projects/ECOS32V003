package CPU_TEST.peripheral.Flash
import spinal.core._
import spinal.lib._
import CPU_TEST.peripheral.Common.{Dio, QspiMaster}
import spinal.lib.fsm._
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.misc._
import CPU_TEST.peripheral.PeripheralConfig

case class AxiFlashIo() extends Bundle{
  val dio = new Dio(4)
  val sck = new Dio(1)
  val csn = new Dio(1)
}

case class AxiFlash(FLASH_BASE:BigInt, FLASH_SIZE:BigInt, cfg: FlashCfg = FlashCfg()) extends Component{
  noIoPrefix()
  val io = new Bundle{
    val axi =slave(Axi4(config = PeripheralConfig.Axi4Cfg))
    val dio = new AxiFlashIo()
  }

  val qspi = new QspiMaster()
  io.dio.csn.oen:=1
  io.dio.csn.o:=qspi.csn.asBits
  io.dio.sck.oen:=1
  io.dio.sck.o:=qspi.sclk.asBits
  io.dio.dio.oen:=qspi.io_en
  io.dio.dio.o:=qspi.io_o
  qspi.io_i:=io.dio.dio.i

  val mapping = SizeMapping(FLASH_BASE, FLASH_SIZE)   // 数据窗口: 读=XIP, 写=页编程数据
  val core = new FlashCore(qspi, cfg)

  if (!cfg.withEraseWrite) {
    val read = new Area {
      // 同一份 AR 状态既展开突发，又保持当前读拍直到 R 握手。
      val ar = io.axi.ar
      val r = io.axi.r
      val valid = Reg(Bool()) init False
      val addr = Reg(cloneOf(ar.addr))
      val id = Reg(cloneOf(ar.id))
      val size = Reg(cloneOf(ar.size))
      val burst = Reg(cloneOf(ar.burst))
      val left = Reg(cloneOf(ar.len))
      val wrapLen = Reg(UInt(4 bits)) // AXI WRAP 仅允许 2/4/8/16 拍
      val mapped = mapping.hit(addr)
      when(valid && mapped) {
        core.cr_read_req(addr - U(FLASH_BASE, 32 bits), size, r.ready)
      }
      r.valid := valid && (!mapped || core.cr_read_ready())
      r.data := Mux(mapped, core.cr_read_data(), B(0, 32 bits))
      r.id := id
      r.last := left === 0
      r.setOKAY()
      ar.ready := !valid || (r.fire && r.last)
      when(ar.fire) {
        valid := True
        addr := ar.addr
        id := ar.id
        size := ar.size
        burst := ar.burst
        left := ar.len
        wrapLen := ar.len(3 downto 0)
      }.elsewhen(r.fire) {
        valid := !r.last
        left := left - 1
        addr := Axi4.incr(addr, burst, wrapLen.resize(8), size, 4)
      }
    }

    val ignoreWrite = new Area {
      // 沿用只读窗口的写入忽略/OKAY 语义。AW 只保存 ID，收到 WLAST 后应答一次。
      val aw = io.axi.aw
      val w = io.axi.w
      val b = io.axi.b
      val receiving = Reg(Bool()) init False
      val responding = Reg(Bool()) init False
      val id = Reg(cloneOf(aw.id))
      aw.ready := !receiving && !responding
      w.ready := receiving
      b.valid := responding
      b.id := id
      b.setOKAY()
      when(aw.fire) { receiving := True; id := aw.id }
      when(w.fire && w.last) { receiving := False; responding := True }
      when(b.fire) { responding := False }
    }
  } else {
    val busCtrl = new Axi4SlaveFactory(io.axi)
    busCtrl.readPrimitive(core.cr_read_data(), mapping, 0, null)
    busCtrl.onReadPrimitive(mapping, haltSensitive = false, null) {
      val stage = busCtrl.readDataStage
      core.cr_read_req(stage.addr - U(FLASH_BASE, 32 bits), stage.size, io.axi.r.ready)
      when(!core.cr_read_ready()) { busCtrl.readHalt() }
    }

    val write = new Area {
      val wdata = Reg(Bits(32 bits))
      val wreq = Reg(Bool()) init False
      val waddr = Reg(UInt(24 bits)) init 0
      val req_waddr = Reg(UInt(24-8 bits)) init 0
      val last_waddr = Reg(UInt(24 bits)) init 0

      val wstate_act = core.cr_write_active()
      val cache_valid = (waddr === (last_waddr + 4)) && (req_waddr === waddr(23 downto 8))

      val bus_waddr = busCtrl.writeAddress().resized

      busCtrl.writePrimitive(wdata, mapping, 0, null)
      busCtrl.onWritePrimitive(mapping, haltSensitive = false, null) { // AW地址命中开始执行
        wdata := io.axi.writeData.data
        busCtrl.writeHalt()
        wreq := True
        waddr := (bus_waddr - U(FLASH_BASE, 32 bits)).resize(24 bits)
      }
      val fsm = new StateMachine {
        val ready : State = new State with EntryPoint {
          whenIsActive {
            when(wreq) {
              when(core.cr_write_ready() && wstate_act && cache_valid) {
                core.cr_write_data(wdata)
                busCtrl.writeHaltRequest := False
                goto(wait_state)
              }.otherwise {
                core.cr_write_req(waddr)
                req_waddr := waddr(23 downto 8)
                when(core.cr_cmd_ready()) { goto(data_wait) }
              }
            }
          }
        }
        val data_wait : State = new State {
          whenIsActive {
            when(core.cr_write_ready()) {
              core.cr_write_data(wdata)
              busCtrl.writeHaltRequest := False
              goto(wait_state)
            }
          }
        }
        val wait_state : State = new State {
          whenIsActive {
            when(!wreq) {
              goto(ready)
            }
          }
        }
      }
      busCtrl.onWritePrimitive(mapping, haltSensitive = true, null) {
        wreq := False
        last_waddr := waddr
      }
    }

    val erase = new Area {
      val regBase = FLASH_BASE + FLASH_SIZE
      val erase_addr = busCtrl.createWriteOnly(UInt(24 bits), regBase + 0x04)
      val erase_req = Reg(Bool()) init False
      busCtrl.onWrite(regBase + 0x04) { erase_req := True }

      when(erase_req) {
        erase_req := False
        core.cr_erase_req(erase_addr)
      }
    }
  }
}


case class FLASH_TEST() extends Component{
  clockDomain.frequency = FixedFrequency(50 MHz)
  val io = new Bundle{
    val spi = new QspiMaster()
  }
  val flash= new FlashDriver(io.spi)
}
