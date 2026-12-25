package CPU_TEST.peripheral.Flash

import CPU_TEST.peripheral.Common.{QspiDriver, QspiDriverCfg, QspiMaster, QspiMode}
import spinal.core._
import spinal.lib.fsm._

/** Flash 驱动/总线配置。
  * @param withEraseWrite 是否支持擦除和写入；默认 false（只生成读逻辑），
  *                      true 时生成擦除+页编程逻辑
  */
case class FlashCfg(
    withEraseWrite: Boolean = false
)

trait FlashDriverApi {
  /** 请求保持到地址和 mode 被 PHY 接收。末沿取走数据才会继续预取。 */
  def dr_read_req(addr: UInt): Unit
  def dr_read_accepted(): Bool
  def dr_read_active(): Bool
  def dr_read_data(): Bits
  def dr_read_valid(): Bool
  def dr_init_done(): Bool
  def dr_cmd_ready(): Bool
  def dr_write_active(): Bool

  def dr_write_req(addr:UInt): Unit
  def dr_write_data(data: Bits): Unit
  def dr_write_ready(): Bool

  def dr_erase_req(addr:UInt):Unit

  def dr_status(): Bool
}

case class FlashDriver(Qspi: QspiMaster, cfg: FlashCfg = FlashCfg()) extends Area with FlashDriverApi{
  val qspi = new QspiDriver(Qspi, QspiDriverCfg(withDivider = false))
  val clkcnt = ClockDomain.current.frequency.getValue.toInt
  private val resetWaitCycles = ((clkcnt.toLong * 30 + 999999) / 1000000).toInt
  private val resetEnd = 6 + resetWaitCycles
  // 写状态寄存器后 tSHSL_W >= 50 ns。下一步自带一拍间隔，余量复用 cnt。
  private val statusWriteGap = Seq.fill((clkcnt - 1) / 20000000)(() => ())
  private val cntWidth = Math.max(1, log2Up(Seq(resetEnd, 31).max + 1))

  private val busy = Bool()
  busy := True
  override def dr_status(): Bool = busy
  //擦除扇区（仅在 withEraseWrite=true 时生成）
  private val erase_area = if (cfg.withEraseWrite) Some(new Area{
    val dataddr = Reg(UInt(24 bits)) init 0
    val pending = Reg(Bool()) init False
  }) else None
  override def dr_erase_req(addr:UInt): Unit={
    if (cfg.withEraseWrite) {
      erase_area.get.pending := True
      erase_area.get.dataddr:=addr
    }
  }
  private val erasePending = if (cfg.withEraseWrite) erase_area.get.pending else False
  private val writeReq = Bool()
  writeReq := False
  private val readReq = Bool()
  private val readAddr = UInt(24 bits)
  private val accepted = Bool()
  private val active = Bool()
  private val consume = Bool()
  readReq := False
  readAddr := 0
  accepted := False
  active := False
  consume := False

  override def dr_read_req(addr: UInt): Unit = {
    readReq := True
    readAddr := addr.resized
  }
  override def dr_read_accepted(): Bool = accepted
  override def dr_read_active(): Bool = active
  override def dr_read_valid(): Bool = active && qspi.dr_wr_ready()
  override def dr_read_data(): Bits = {
    consume := True
    qspi.dr_wr_rdata()
  }
  override def dr_cmd_ready(): Bool = fsm.isActive(fsm.ready) && !erasePending
  override def dr_write_active(): Bool =
    if (cfg.withEraseWrite) fsm.isActive(fsm.fastwrite.get) else False

  // 初始化只经过 boot/rst/init，完成后不会再回到这些状态（除非复位）。
  override def dr_init_done(): Bool =
    fsm.isStarted && !fsm.isActive(fsm.rst) && !fsm.isActive(fsm.init)
  //写状态（仅在 withEraseWrite=true 时生成）
  private val write_area = if (cfg.withEraseWrite) Some(new Area{
    val dataddr = Reg(UInt(24 bits)) init 0
    val datready = Bool(); datready := False
    val datvalid = Bool(); datvalid := False
  }) else None
  override def dr_write_req(addr: UInt): Unit={
    if (cfg.withEraseWrite) {
      writeReq := True
      when(dr_cmd_ready()) { write_area.get.dataddr := addr }
    }
  }
  override def dr_write_data(data:Bits): Unit = {
    if (cfg.withEraseWrite) {
      require(data.getWidth<=32 && data.getWidth%8==0)
      write_area.get.datvalid:=True
      qspi.dr_wr_req(data,U((data.getWidth>>2).toInt,8 bits),QspiMode.Qspi, true)
    }
  }
  override def dr_write_ready(): Bool = {
    if (cfg.withEraseWrite) write_area.get.datready else False
  }


  val fsm = new StateMachine{
    val cnt = Reg(UInt(cntWidth bits)) init 0
    val next = Bool()
    next := isStarted // BOOT 不推进计数器，rst 的第 0 步必须发出 0x66
    val crm = Reg(Bool()) init False
    when(next){cnt:=cnt+1}

    def waitspi():Unit={next:=qspi.dr_wr_ready()}

    val rst = new State with EntryPoint{
      whenIsActive{
        switch(cnt){
          val state=Seq[() => Unit](
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x66,U(8,8 bits),QspiMode.Spi, true);},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);},
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x99,U(8,8 bits),QspiMode.Spi, true);},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);},
          )

          for((step,i)<- state.zipWithIndex){
            is(i){step()}
          }
          is(resetEnd){cnt:=0;goto(init)}
          default{}
        }
      }
    }
    val init = new State{
      whenIsActive{
        switch(cnt){
          val state = Seq[() => Unit](
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x06,U(8,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True)},

            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x35,U(8,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_wr_req(B(0,32 bits),8,QspiMode.Spi, false)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);when(qspi.dr_wr_rdata()(1)){goto(ready)}},//判断数据是否可以读
            //写QE位
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x01,U(8,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_wr_req(0x00,U(8,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_wr_req(0x02,U(8,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True)}
          ) ++ statusWriteGap ++ Seq[() => Unit](
            //读取BUSY位
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x0500,U(16,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);when(qspi.dr_wr_rdata()(0)){cnt:=cnt-3}},
            //验证QE位
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x3500,U(16,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);when(!qspi.dr_wr_rdata()(1)){cnt:=0}.otherwise{goto(ready)}},
          )
          for((step,i)<- state.zipWithIndex){
            is(i){step()}
          }
        }
      }
    }
    // 地址和 mode 正好占 8 个四线时钟。冷读紧接 0xEB，CRM 则直接开帧。
    def sendAddress(): Unit = {
      qspi.dr_wr_req(readAddr.asBits ## B(0xA0, 8 bits), 8, QspiMode.Qspi, true)
      accepted := True
      cnt := 2
    }
    val ready: State = new State {
      whenIsActive {
        cnt := 0
        busy := erasePending || writeReq || readReq
        if (cfg.withEraseWrite) {
          when(erasePending) {
            erase_area.get.pending := False
            goto(erase.get)
          }.elsewhen(writeReq) {
            goto(fastwrite.get)
          }
        }
        when(readReq && !erasePending && !writeReq && qspi.dr_wr_ready()) {
          qspi.dr_io_cs(False)
          when(crm) {
            sendAddress()
          }.otherwise {
            qspi.dr_wr_req(0xEB, 8, QspiMode.Spi, true)
            cnt := 1
          }
          goto(fastread)
        }
      }
    }
    val fastread = new State {
      onExit(crm := True)
      whenIsActive {
        next := qspi.dr_wr_ready()
        switch(cnt) {
          is(1) { when(qspi.dr_wr_ready()) { sendAddress() } }
          is(2) { qspi.dr_wr_req(0, 4, QspiMode.Qspi, false) } // dummy
          is(3) { qspi.dr_wr_req(0, 8, QspiMode.Qspi, false) } // 首字
          is(4) {
            active := True
            next := False
            when(qspi.dr_wr_ready()) {
              when(readReq || writeReq || erasePending) {
                // 已停钟可直接关帧；若本拍才产生末次下降沿，再保持 CS 一拍。
                when(qspi.dr_wr_last_fall()) { cnt := 5 }.otherwise {
                  qspi.dr_io_cs(True)
                  goto(ready)
                }
              }.elsewhen(consume) {
                qspi.dr_wr_req(0, 8, QspiMode.Qspi, false)
              }
            }
          }
          is(5) { qspi.dr_io_cs(True); goto(ready) }
        }
      }
    }
    val erase: Option[State] = if (cfg.withEraseWrite) Some(new State{
      val erase_addr=erase_area.get.dataddr
      val busy = Reg(Bool()) init False
      whenIsActive{
        switch(cnt){
          val state = Seq(
            ()=>{when(crm){qspi.dr_io_cs(False);qspi.dr_wr_req(0,U(8,8 bits),QspiMode.Qspi, true);crm:=False}.otherwise{cnt:=4}},//CRM 退出帧: 假地址+mode 0x00 清掉 flash 的 mode_reg
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(False);qspi.dr_wr_req(0x06,U(8,8 bits),QspiMode.Spi, true)},//写使能(擦除是非读命令, 退出 CRM)
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(False);qspi.dr_wr_req(0x20,U(8,8 bits),QspiMode.Spi, true)},//擦除4KB 扇区
            ()=>{waitspi()},
            ()=>{qspi.dr_wr_req(erase_addr.asBits,U(24,8 bits),QspiMode.Spi, true)},//擦除
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},
            ()=>{waitspi()},
            //等待BUSY
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x0500,U(16,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);
            when(qspi.dr_wr_rdata()(0)){cnt:=cnt-3}
            .otherwise{goto(ready)}},
            )
          for((steps,i)<-state.zipWithIndex){
            is(i){steps()}
          }
        }
      }
    }) else None
    val fastwrite: Option[State] = if (cfg.withEraseWrite) Some(new State{
      val waddr = write_area.get.dataddr
      val datavalid = write_area.get.datvalid
      val dataready = write_area.get.datready
      whenIsActive{
        switch(cnt){
          val state = Seq[() => Unit](
            //写使能
            ()=>{when(crm){qspi.dr_io_cs(False);qspi.dr_wr_req(0,U(8,8 bits),QspiMode.Qspi, true);crm:=False}.otherwise{cnt:=4}},//CRM 退出帧: 假地址+mode 0x00 清掉 flash 的 mode_reg
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},
            ()=>{waitspi()},
            ()=>{;qspi.dr_io_cs(False);qspi.dr_wr_req(0x06,U(8,8 bits),QspiMode.Spi, true)},//页编程是非读命令, 退出 CRM
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},

            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(False);qspi.dr_wr_req(0x32,U(8,8 bits),QspiMode.Spi, true)},
            ()=>{waitspi()},
            ()=>{qspi.dr_wr_req(waddr.asBits,U(24,8 bits),QspiMode.Spi, true)}, //写地址(0x32 地址走单线, 只有数据是四线)
            ()=>{waitspi()},
            //写数据流式步: 一次最大 32 字; 跨页/有读请求/16 拍无新数据 → 退出提交
            ()=>{
              dataready:=True
              when(datavalid){
                cnt:=cnt-1
              }
              next := readReq || writeReq || erasePending
            },
            ()=>{waitspi()},
            ()=>{qspi.dr_io_cs(True)},
            //等待数据写完
            ()=>{waitspi()},
            () => {qspi.dr_io_cs(False);qspi.dr_wr_req(0x0500,U(16,8 bits),QspiMode.Spi, true)},
            () => {waitspi()},
            () => {qspi.dr_io_cs(True);when(qspi.dr_wr_rdata()(0)){cnt:=cnt-3}.otherwise{goto(ready)}},
          )
          for((step,i)<- state.zipWithIndex){
            is(i){step()}
          }
        }
      }
    }) else None
  }
}

// //记住加保护位 当该位置被写入的时候才能正常写FLASH
// case class AxiFlash(FLASH_BASE:BigInt,FLASH_SIZE:BigInt) extends Component{
//   noIoPrefix()
//   val io = new Bundle{
//     val axi =slave(Axi4(config = PeripheralConfig.Axi4Cfg))
//     val qspi_sck = out Bool()
//     val qspi_csn = out Bool()
//     val qspi_qio = inout(Analog(Bits(4 bits)))
//   }

//   val qspi = new QspiMaster()
//   io.qspi_csn:=qspi.csn
//   io.qspi_sck:=qspi.sclk
//   for(i<-0 until 4){when(qspi.io_en(i)){io.qspi_qio(i):=qspi.io_o(i)}}
//   qspi.io_i:=io.qspi_qio


//   val mapping = SizeMapping(FLASH_BASE, FLASH_SIZE)   // 数据窗口: 读=XIP, 写=页编程数据
//   val regMapping = SizeMapping(FLASH_BASE + FLASH_SIZE, 0x1000)   // 寄存器窗口: CTRL/STATUS/EADDR
//   val flash = new FlashDriver(qspi)
//   val busCtrl = new Axi4SlaveFactory(io.axi)

//   busCtrl.readPrimitive(flash.rdata, mapping,0,null)   // R 通道数据来源
//   busCtrl.writePrimitive(flash.wdata, mapping,0,null)

//   val read = new Area{
//   val rdbusy = Reg(Bool()) init False
//   busCtrl.onReadPrimitive(mapping, haltSensitive = false, null) {//AR地址命中开始执行
//     when(!rdbusy) {
//       when(flash.dr_dataready()){
//         rdbusy         := True
//         flash.dr_read((busCtrl.readAddress() - U(FLASH_BASE)).resized)
//       }
//       busCtrl.readHalt()
//     }
//     when(rdbusy && !flash.dr_dataready()) {
//       busCtrl.readHalt()                  // 数据没好,压住 R 通道
//     }
//   }
//   busCtrl.onReadPrimitive(mapping, haltSensitive = true, null) {//R，Fire开始执行
//     rdbusy    := False
//   }

//   val write = new Area{
//     val wdbusy =Reg(Bool()) init False
//     busCtrl.onWritePrimitive(mapping,haltSensitive = false,null){//AW/W 命中开始执行
//       when(!wdbusy){
//         when(flash.dr_dataready()){
//           wdbusy:=True
//           when(regs.protect){   // 保护位未解锁: 静默丢弃, B 照常返回
//             flash.dr_write((busCtrl.writeAddress() - U(FLASH_BASE)).resized,io.axi.writeData.data,io.axi.writeData.last)
//           }
//         }
//         busCtrl.writeHalt()                     // 数据没被接走前压住写通道
//       }
//       when(wdbusy && !flash.dr_dataready()){
//         busCtrl.writeHalt()                     // 写没完成,继续压
//       }
//     }
//     busCtrl.onWritePrimitive(mapping,haltSensitive = true,null) {//写接收完成(B fire)
//       wdbusy:=False
//     }
//   }

//   // 控制/状态寄存器窗口: 0x00 CTRL(bit0 保护解锁, bit1 擦除触发自清零) 0x04 STATUS(bit0 busy) 0x08 EADDR
//   val regs = new Area{
//     val protect = Reg(Bool()) init False
//     val eaddr   = Reg(UInt(24 bits)) init 0
//     busCtrl.readAndWrite(protect, FLASH_BASE + FLASH_SIZE, 0)     // CTRL bit0: 1=解锁写/擦
//     busCtrl.read(!flash.dr_getfinish(), FLASH_BASE + FLASH_SIZE + 4, 0)   // STATUS bit0: busy
//     busCtrl.readAndWrite(eaddr, FLASH_BASE + FLASH_SIZE + 8, 0)   // EADDR: 待擦除扇区地址
//     busCtrl.onWritePrimitive(regMapping,haltSensitive = false,null){//CTRL bit1: 擦除触发, 仅解锁时生效
//       when((busCtrl.writeAddress() - U(FLASH_BASE + FLASH_SIZE)) === 0 && io.axi.writeData.data(1) && protect){
//         flash.dr_erase(eaddr)
//       }
//     }
//   }
//   }
//   // busCtrl.printDataModel()
// }

// case class FLASH_TEST() extends Component{
//   clockDomain.frequency = FixedFrequency(50 MHz)
//   val io = new Bundle{
//     val spi = new QspiMaster()
//   }
//   val flash= new FlashDriver(io.spi)
// }