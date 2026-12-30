# ICS55 MPW 的 post_floorplan DEF 审计

在仓库根目录运行。将最后一个参数换成实际的 ECC 输出路径，普通 `.def` 和 `.def.gz` 均可。

```sh
source Peripheral/spinal/target/atim-tools/pr-env
python3 -B mpw/backend/audit.py /path/to/ChipTop_post_floorplan.def.gz \
  --bond /path/to/bond.csv --lef "$ECC_PDK_ROOT/IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef"
```

程序仅用 Python 3 标准库，只读指定文件，向标准输出写一份 JSON。仅检查 DEF 时可以省略两个附加选项。完整验证同时传入供电环 LEF 和键合草案。退出码 `0` 表示所有检查通过，`1` 表示已生成报告且 `defects` 非空，`2` 表示参数、读取或解析失败，原因写入标准错误。检查脚本应同时看退出码和 `defects`，单项失败时仍会继续检查其他项目。

## 读报告

- `dbu_per_um` 来自 `UNITS DISTANCE MICRONS`。`die_um` 和各宏的 `bbox_um` 依次为左、下、右、上坐标，`size_um` 为裸片宽和高。几何比较使用整数，保留非零原点。按 DEF 放置后的左下角计算包围盒，`E/W/FE/FW` 交换宽高。边界相切允许，正面积相交才报错。
- `macros` 按实例列出型号、方向、坐标和各电源脚对应的 SPECIALNETS。`inventory` 报数量不符，`unplaced` 报没有可用放置的实例，`bounds`、`macro_overlap`、`macro_io_overlap` 分别报越界、宏间相交和侵入 IO 单元。
- `io` 按 master 统计全部已识别的环单元。`signal_count`、`roles` 和 `signals` 分别给出信号总数、用途数量和逐实例端口。`signals` 缺陷包含缺失、重复、无法识别及 pad 类型不符。
- `sides` 用 S、N、W、E 表示下、上、左、右，各边列出四种供电 pad 数、POC、filler、信号数及型号明细。仅将正确贴边的单元纳入区间扫描。`gaps_um` 每项为 `[边, 起点, 终点, 缺口宽度]`，上下边沿 x 递增，左右边沿 y 递增。`ring_overlap`、`off_edge`、`corners` 分别记录重叠、未贴边和角单元位置问题。
- `specialnets` 按网给出声明的连接对数 `connections`、各层非零线段数 `segments`、非零面积矩形数 `rectangles`、各型号过孔出现次数 `vias` 和水平 RDL 线段数 `horizontal_rdl`。`rdl_without_rv_dbu` 为缺少过孔的 `[左端 x, 右端 x, y]`，单位是原始 DBU，便于回查 DEF。

## 验收基准

四个零原点宏各一份。尺寸用于独立复算放置范围，单位 µm。

| master | 宽 | 高 | 接 VDD | 接 VSS |
|---|---:|---:|---|---|
| `PLL_TOP` | 200 | 120 | AVDD、DVDD、DVDD_DRV | AVSS、DVSS、DVSS_DRV |
| `ics55_ecos_sram_2048x32_m8` | 303.415 | 148.555 | VDD | VSS |
| `ics55_ecos_sram_3072x32_m8` | 303.415 | 213.555 | VDD | VSS |
| `ics55_ecos_rom_1024x32_m8_b1` | 162.680 | 50.985 | VDD | VSS |

信号以 `mpw/rtl/ChipTop.sv` 的 56 个端口位为准。逐个匹配 `NETS` 中与焊盘 `PAD` 或 `XIN` 同网的 `( PIN 端口 )`。无顶层 PIN 时使用网名，忽略大小写和反斜杠转义。将 ECC 使用的 `gpio_0`、`flash_dq_2` 等总线命名规范化为带方括号的形式。无法辨认的连接记为 `unknown`。`--bond` 校验 80 个位置的顺序、每个信号及电源脚的边、偏移量与物理实例，兼容 iFP 自动重命名的 IO_POWER 单元。

| 类型 | 数量 | 端口 |
|---|---:|---|
| PDBSDU | 40 | `gpio[0]` 至 `gpio[39]` |
| PDBSDU | 6 | `flash_dq[0]` 至 `flash_dq[3]`、`flash_sck`、`flash_csn` |
| PDISDU | 9 | `boot0`、`tamper`、`bkin`、`spi1_csn`、`spi2_csn`、`lsi`、`por_n`、`nrst_n`、`pll_mode` |
| POSCXFR | 1 | `clkin` 接 XIN |

按 CDG 环深 119.5 µm 和四个同边长 PCORNER 扫描角间的整个区间，任何正宽度空隙都会报告。每边至少一组 PVDD1、PVSS1、PVDD2、PVSS2，四类数量须相等。同边相邻同类供电 pad 起点间距超过 1000 µm 报 `supply_spacing_um`。全环要求一个 PVDDPOC。PFILL2 的 POC 覆盖不完整，即使几何无缝也单列 `poc`。

### 电源证据分开判断

1. `macro_pins` 和 `io_pins` 检查 SPECIALNETS 中的显式实例及 `( * 引脚 )` 通配连接。每个脚必须只归到指定网。所有环单元的 VDD、VSS、VDDD、VSSD、POC 分别归 VDD、VSS、VDDIO、VSSIO、POC。PLL 按本项目共用核心供电检查。普通 NETS 中的异网连接另报 `ordinary_net_conflict`。
2. `missing_specialnets` 报缺网。只有连接声明、零宽路径、零长线段或过孔时记 `no_metal`。IO 电源和 POC 依靠相邻单元金属拼接，DEF 往往没有单独布线。提供 `--lef` 时按实际方向遍历闭环，逐对检查同一电源网、相接边界及 MET4 引脚矩形的重叠宽度。所有相邻边界均通过时才接受该环网的拼接证据，缺口或错网按 `abutment` 报错。
3. VDD 和 VSS 还要求存在水平 RDL。`no_rdl` 表示没有水平线段，`rdl_contact` 表示有线段找不到同网、同 y、落在闭区间内的 `RV_` 过孔。接受 RDL 或 T4M2 上记录的过孔，以及 `*` 复用坐标。

## 范围与复核

审计针对 ECC 矩形 DIEAREA、分行 END 标记、分号结束记录及常规 SPECIALNETS 路径和 RECT。按当前项目的宏、CDG 单元和端口表识别实例。更换库、端口命名或电源域时需同步核对常量。工程基准可对照 `mpw/backend/io.json`、`mpw/backend/project.py` 及 Frame 的 `integration/backend` 与 `integration/scripts/ecc_flow.py`。

引脚归网和网内存在走线都无法证明金属确实接触每个宏引脚。程序不展开 GDS 中的单元内部几何、过孔阵列或完整导通图，也不判定每端口接触数、压降、DRC 或 LVS。通过表示上述 DEF 检查均满足，仍需用物理验证结果签核。

已用合成 DEF 和 gzip 对照验证非零原点、旋转、边界相切、四边填充及显式和通配供电脚。负例覆盖宏重叠和越界、重复端口、缺口、缺网、错接、缺线、缺过孔及文件截断。此验证未运行 ECC。
