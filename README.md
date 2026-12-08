# axis_phase_accel

基于 SystemVerilog 的 AXI-Stream 相位处理 FPGA 学习项目，使用 Vivado / XSim 开发和验证。

数据通路包含前一帧数据缓存、复共轭乘法、偏振合并、CORDIC 相位计算、相位解缠和空间差分；另包含 AXI-Lite 配置寄存器及 CDC 模块。部分控制及顶层模块仍在开发中，上传不代表所有模块已完成集成验证。

## 目录

| 路径 | 内容 |
| --- | --- |
| `rtl/common/` | AXI-Stream 弹性寄存器、同步 FIFO |
| `rtl/datapath/` | 相位处理数据通路模块 |
| `rtl/control/` | AXI-Lite 寄存器及控制模块 |
| `rtl/cdc/` | 复位同步、跨时钟域模块 |
| `rtl/top/` | 数据通路及系统顶层 |
| `tb/unit/` | 单模块 testbench |
| `tb/integration/` | 集成 testbench、回归说明及历史验证记录 |
| `constraints/` | 时序约束文件 |
| `scripts/` | 工程重建及仿真脚本 |

## 创建 Vivado 工程

原本地工程使用 Vivado 2022.2，器件为 `xc7z100ffv900-2`。在仓库根目录执行：

```powershell
vivado -mode batch -source scripts/create_project.tcl
```

脚本从仓库中的 RTL、testbench 和约束创建 `bulid/github_project/axis_phase_accel.xpr`，设计顶层为 `axis_phase_datapath`，默认仿真顶层为 `tb_axis_phase_datapath_regression`。该脚本只创建工程，不自动运行综合或仿真，也不复制原工程的全部运行设置。

可指定其他输出目录和器件：

```powershell
vivado -mode batch -source scripts/create_project.tcl -tclargs bulid/my_project xc7z100ffv900-2
```

若 Vivado 不在 PATH 中，请使用本机 `vivado.bat` 的完整路径。构建目录、Vivado 工程文件、日志和波形由 `.gitignore` 排除；源码、约束、脚本和验证说明保留在版本管理中。

## 数据通路集成回归

在 PowerShell 中执行：

```powershell
./scripts/run_integration_regression.ps1 -VivadoBin 'D:/Vivado/2022.2/bin' -Cases smoke
./scripts/run_integration_regression.ps1 -VivadoBin 'D:/Vivado/2022.2/bin' -Waves
```

将 `-VivadoBin` 修改为本机 Vivado 的 `bin` 路径。脚本直接编译数据通路及集成 testbench，每次运行生成独立的 `bulid/regression/` 子目录。

场景、结果判定和历史验证范围见 [集成回归说明](tb/integration/REGRESSION.md)。历史报告描述对应版本的结果；当前源码是否通过，需以重新运行回归的结果为准。
