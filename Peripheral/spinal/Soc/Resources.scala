package CPU_TEST.Soc

import CPU_TEST.peripheral.Mux.MuxConfig

/** Stable IDs. A reservation does not enable an absent peripheral. */
object Resources {
  val base = 0x40000000L
  val size = 0x40000
  def page(n: Int): Long = { require(n >= 0 && n < 64); base + 4096L*n }
  val irqGroup = page(16)
  val gpioB = page(17); val gpioC = page(18); val exti = page(19)
  val rtc = page(20); val bkp = page(21); val pwr = page(22); val info = page(23)
  // name, page, RCC bit, PLIC ID, first DMA request, first MUX slot
  case class Leaf(name: String, index: Int, gate: Int, irq: Int, request: Int, slot: Int) {
    val address = page(index)
  }
  val uart2 = Leaf("USART2",32,11,19,32,79)
  val uart3 = Leaf("USART3",33,12,20,34,84)
  val spi2  = Leaf("SPI2",34,13,21,36,89)
  val i2c2  = Leaf("I2C2",35,14,22,38,96)
  val gtim2 = Leaf("GTIM2",36,15,23,40,69)
  val gtim3 = Leaf("GTIM3",37,16,24,46,74)
  val serial = Seq(uart2,uart3,spi2,i2c2)
  val timers = Seq(gtim2,gtim3)
  val adc = page(48); val touch = page(49); val usb = page(50)
  val groupFirst = 25
  val gateCapacity = 32
  val rtcOutput = 98
  val slotCount = rtcOutput + 1
  def gpioSlot(i: Int): Int = { require(i >= 0 && i < 40); if (i < 16) i else i + 29 }
  def mux(pins: Int, expanded: Boolean): MuxConfig = {
    require(pins >= 1 && pins <= 40)
    val count = if (expanded) slotCount else 45 + (pins-16).max(0)
    MuxConfig(pinCount=pins, functionCount=count, resetSlots=(0 until pins).map(gpioSlot),
      disconnectedHigh=Set(23,28,30) ++ (if (expanded) Set(80,82,85,87,90) else Set.empty[Int]),
      reservedOutput=Some(32), legacyInputs=true)
  }
  val leaves = serial ++ timers
  require(leaves.map(_.gate).distinct.size == leaves.size && leaves.forall(_.gate < gateCapacity))
  require(leaves.map(_.irq).distinct.size == leaves.size && leaves.forall(_.irq < groupFirst))
  val extendedPages = Seq(irqGroup,gpioB,gpioC,exti,rtc,bkp,pwr,info,adc,touch,usb) ++ leaves.map(_.address)
  require(extendedPages.distinct.size == extendedPages.size)
}
