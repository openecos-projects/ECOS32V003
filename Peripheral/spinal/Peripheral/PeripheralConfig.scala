package CPU_TEST.peripheral
import spinal.lib.bus.amba4.axi._
import spinal.lib.bus.amba4._
import spinal.lib.bus.amba4.axilite.AxiLite4
import spinal.lib.bus.amba4.axilite.AxiLite4Config
import spinal.lib.bus.amba4.apb.Apb4Config
import spinal.lib.bus.amba3.ahblite.AhbLite3
import spinal.lib.bus.amba3.ahblite.AhbLite3Config

object PeripheralConfig{
    def Axi4Cfg:Axi4Config=Axi4Config(
        addressWidth = 32,
        dataWidth = 32,
        idWidth = 1,
        useRegion = false,
        useBurst  = true,
        useLock   = false,
        useCache  = false,
        useSize   = true,
        useQos    = false,
        useLen    = true,
        useLast   = true,
        useResp   = true,
        useProt   = false,
        useStrb   = true,
    )
    def Axi4LiteCfg:AxiLite4Config=AxiLite4Config(
        dataWidth = 32,
        addressWidth = 32,
    )
    def Apb4Cfg:Apb4Config=Apb4Config(
        dataWidth = 32,
        addressWidth = 32,
    )
    def Ahb4Cfg:AhbLite3Config=AhbLite3Config(
        addressWidth = 32,
        dataWidth = 32
    )
}