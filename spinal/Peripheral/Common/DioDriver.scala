package CPU_TEST.peripheral.Common
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba3.apb._
import spinal.lib.com.spi._
import spinal.lib.fsm._


case class Dio(len:Int) extends Bundle{
  val o =  out(Bits(len bits))
  val i =  in(Bits(len bits))
  val oen =  out(Bits(len bits))
}