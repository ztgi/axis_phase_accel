## Pattern_tx_engine优化的五个版本
c71843a：word-level 并行生成基线  
80fd734：pattern_cursor → pattern_index  
c89c835：63/127-bit 输出网络拆分  
39925dc：TX Sequence V2 descriptor / append 结构  
e38aee7：append_meta → next_plan → current_plan  
e53f15d：当前 production baseline



| **<font style="color:rgb(39,51,58);">阶段</font>** | **<font style="color:rgb(39,51,58);">主要问题</font>** | **<font style="color:rgb(39,51,58);">核心手段</font>** | **<font style="color:rgb(39,51,58);">新的瓶颈</font>** |
| :---: | :---: | --- | :---: |
| 最早结构 | 64 次逐 lane 状态推进 | 把状态推进提升到word 粒度 | 127-bit cursor/rotate 反馈 |
| c71843a | 宽pattern_cursor 反馈 | 低位宽pattern_index | 63/127 共用输出网络 |
| 80fd734 | 动态mode/len 进入 64-lane 网络 | 63/127 定长网络拆分 | phase/output route |
| c89c835 后 | descriptor/append 组合复杂度上升 | descriptor look-ahead | append data/mask |
| e38aee7 | metadata→shift→output 仍过深 | meta→next_plan→current_plan | descriptor look-ahead control/route |






### 、 核心状态：
##### reg [126:0] phase_pattern;--------------------------当前 phase 对应的周期 pattern  
##### reg [126:0] pattern_cursor:--------------------------以 bit0 对准“下一有效 pattern bit”的 127-bit 周期数据窗口（不是数值指针）
##### reg [39:0]   phase_pos;------------------------------当前已经走到这个 phase 的哪个位置
##### reg              running;---------------------------------发送引擎现在是不是正在真正生成数据
##### reg         	    phase_start_pending;------------------是否还有一个phase-start事件没发


## 、重要代码片段
###  旧版 RTL核心逻辑
// -----------------------------------------------------------------------------  
// 旧结构示意：根据仓库历史文档和 timing 结果重构  
// 注意：以下代码不是恢复出的原始 RTL，仅用于说明旧版 loop-carried dependency。  
// -----------------------------------------------------------------------------

```verilog
always @* begin
  // 将寄存器状态复制到组合临时变量
  t_running             = running;
  t_patterns_done       = patterns_done;
  t_pattern_bit_idx     = pattern_bit_idx;
  t_gap_remaining       = gap_remaining;
  t_phase_start_pending = phase_start_pending;
  t_phase_offset        = phase_offset;
  txdata_next     = 64'b0;
  valid_mask_next = 64'b0;

  for (lane = 0; lane < 64; lane = lane + 1) begin
    if (t_running && enable) begin

      // gap 状态
      if (t_gap_remaining != 0) begin
        txdata_next[lane]     = 1'b0;
        valid_mask_next[lane] = 1'b0;

        // 本 lane 修改状态，
        // 下一 lane 会继续读取修改后的 t_gap_remaining
        t_gap_remaining = t_gap_remaining - 1'b1;

      end else begin
        // 输出当前 pattern bit
        txdata_next[lane]     = base_pattern[t_pattern_bit_idx];
        valid_mask_next[lane] = 1'b1;

        // 本 lane 消耗一个 pattern bit
        t_pattern_bit_idx = t_pattern_bit_idx + 1'b1;

        // 当前 pattern 周期结束
        if (t_pattern_bit_idx == pattern_len) begin
          t_pattern_bit_idx = 0;
          t_patterns_done   = t_patterns_done + 1'b1;

          // 达到指定 repeat 后插入 gap
          if (t_patterns_done == insert_after)
            t_gap_remaining = gap_len_bits;

          // 当前 phase 的所有 repeat 完成
          if (t_patterns_done == repeat_cycles) begin
            t_patterns_done = 0;

            if (phase_shift_en) begin
              t_phase_offset =
              t_phase_offset + 1'b1;
              t_phase_start_pending = 1'b1;
            end else if (!loop_en) begin
              t_running = 1'b0;
            end
          end
        end
      end
    end
  end
end
```

### 逐bit推进示意图
```puml
@startuml
skinparam sequence {
  ArrowColor #1565C0
  LifeLineBorderColor #1565C0
  ParticipantBackgroundColor #E3F2FD
  ParticipantBorderColor #1565C0
  ParticipantFontName Arial
}

title 寄存器状态流转与 Lane 级联生成时序图

participant "当前寄存状态\n(Current Register)" as Reg
participant "Lane 0" as L0
participant "Lane 1" as L1
participant "..." as Dots
participant "Lane 63" as L63
participant "下一拍状态输出\n(Next Cycle Output)" as Next

Reg -> L0 : 读取初始 t_* 状态
activate L0
L0 -> L0 : 决定 pattern/gap/phase\n生成 bit0
L0 -> L1 : 传递更新后的 t_* 状态
deactivate L0

activate L1
L1 -> L1 : 生成 bit1
L1 -> L1 : 再次更新 t_* 状态
L1 -> Dots : 传递更新后的 t_* 状态
deactivate L1

activate Dots
Dots -> Dots : ... 串行级联处理 ...
Dots -> L63 : 传递前 62 个 Lane 累计后的 t_* 状态
deactivate Dots

activate L63
L63 -> L63 : 读取前 63 个 Lane 累计后的状态\n生成 bit63
L63 -> Next : 传递最终累计状态
deactivate L63

activate Next
Next -> Next : 生成 txdata_next
Next -> Next : 生成 valid_mask_next
Next -> Reg : 更新为下一状态
deactivate Next

@enduml
```





所以综合工具不能把它简单变成：

```plain
           initial state
         /    |    |    \
      lane0 lane1 lane2 ... lane63
```

而是导致了64 个 lane 串行推进状态的组合循环，同时把状态更新、gap/phase 判断和数据生成串成了跨 lane 的超长依赖链



### 最差路径
```plain
Startpoint : patterns_done_reg[4]
Endpoint   : txdata_reg[63]
Data delay : 196.362 ns
Clock      : 20.000 ns
WNS        : -176.773 ns
TNS        : -35096.727 ns
Failing EP : 256
```



为什么时序最差是Startpoint : patterns_done_reg[4]->Endpoint   : txdata_reg[63]

```mermaid
flowchart LR
    A["patterns_done_reg[4]<br/>起点寄存器 Q"] --> B["pattern 是否完成?"]
    B --> C["是否进入 gap?"]
    C --> D["是否切换到下一 phase?"]
    D --> E["lane0 输出/状态推进"]
    E --> F["lane1 输出/状态推进"]
    F --> G["lane2 输出/状态推进"]
    G --> H["..."]
    H --> I["lane63 输出选择"]
    I --> J["txdata[63]"]
    J --> K["txdata_reg[63]<br/>终点寄存器 D"]
```

在第一版 GT 发送逻辑中，`patterns_done_reg[4]` 属于 pattern 完成状态的一部分。  
该状态位会参与当前发送状态的判断，例如：

+  pattern 是否已经重复完成； 
+  是否需要切入 gap； 
+  是否需要切到下一 phase； 
+  当前 lane 应输出 pattern bit 还是 0。 

由于第一版实现采用 按 lane 逐 bit 推进状态 的方式生成一个 64-bit `txdata` word，因此后面的 lane 会依赖前面 lane 推进后的状态结果。  
其中 `txdata[63]` 处于 64 个 lane 中最末端，需要经过最长的组合判断链，因此从 `patterns_done_reg[4]` 到 `txdata_reg[63]` 的路径最容易形成最差时序路径。



### LUT数量：
每处理一个 bit，都可能需要：

1. pattern rollover判断
2. repeat判断
3. gap判断
4. phase判断
5. loop判断
6. 几个mux
7. 几个加法器

第一版相当于：lane0：一套状态推进逻辑   lane1：又一套   lane2：又一套   lane3：又一套

所以历史结果里 Engine LUT 曾经达到：25,701 LUT



### 总结
```plain
S0
 ↓
lane0 状态推进 → S1
 ↓
lane1 状态推进 → S2
 ↓
lane2 状态推进 → S3
 ↓
...
 ↓
lane63 状态推进 → S64
```

这里的 `S1、S2 ...` 并不是寄存器，而是同一个时钟周期中的组合中间结果。因此 RTL 看起来是在计算 64 个 lane，综合后本质上却形成了大量重复的状态判断与数据选择逻辑。

这同时带来两个问题。第一是资源开销大：每一级都可能包含比较器、MUX、加法器等逻辑，虽然综合器能够进行部分逻辑共享和优化，但整体仍存在大量重复组合计算。GT 工程的历史综合结果中，Engine 曾达到 25,701 LUT，与这种逐 bit 展开的实现方式相吻合。

第二是组合路径过深：后面的 lane 需要使用前一个 lane 计算出的临时状态，因此并不是 64 套真正独立的并行逻辑，而是形成了 `lane0 → lane1 → ... → lane63` 的级联依赖。特别是 `txdata[63]` 必须等待此前所有可能影响发送状态的判断完成，因此容易成为最深的输出路径。

## 第一次优化
#### 主要逻辑修改
```systemverilog
// c71843a：真实 RTL
for (lane = 0; lane < 64; lane = lane + 1) begin
  if (word_active_calc && (lane < remaining_rel)) begin
    if ((lane >= current_gap_start_rel) &&
            (lane < current_gap_end_rel)) begin
      txdata_calc[lane]     = 1'b0;
      valid_mask_calc[lane] = 1'b0;
    end else begin
      valid_mask_calc[lane] = 1'b1;
      if (lane < current_gap_start_rel)
        txdata_calc[lane] = pattern_cursor[lane];
      else
        txdata_calc[lane] = current_after_gap_vec[lane];
    end
  end
end


```

 重构并未取消 64-lane `for` 循环，而是将循环职责从“逐 lane 生成数据并推进状态”改为“基于稳定 word-level 状态并行选择各 lane 数据”，从而切断跨 lane 的 loop-carried dependency。  

<!-- 这是一个文本绘图，源码为：@startuml
skinparam activity {
  BackgroundColor #E8F5E9
  BorderColor #2E7D32
  ArrowColor #2E7D32
  FontName Arial
}
skinparam partition {
  BackgroundColor #FAFAFA
  BorderColor #BDBDBD
}

title 新版架构：Lane 并行计算与全局状态更新路径

start

partition "并行预计算 (Word-level)" {
  :phase_pos / gap / pattern_cursor;
  
  fork
    :word-level 预计算;
  fork again
    :word-level 预计算;
  fork again
    :...;
  fork again
    :word-level 预计算;
  end fork
  
  :┌────┬────┬──── ... ────┐\nlane0 lane1 lane2 ... lane63;
  note right: 64 个 Lane 之间\n**不再互相依赖**
}

partition "全局状态更新路径 (Critical Path)" {
  :phase_pos;
  :gap位置 / 有效bit数;
  :rotate_sequence;
  :127-bit pattern_cursor_next;
  note right: 独立的全局状态\n更新关键路径
}

stop

@enduml -->
![](https://cdn.nlark.com/yuque/__puml/232b08546c5d74b4ce50f9606c155383.svg)

 c71843a 已经消除了“lane n 更新状态 → lane n+1 读取新状态”的 64-step loop-carried dependency，但仍保留了 word-level 的 127-bit 动态 shift / rotate 与 pattern_cursor 反馈，因此它解决了第一类超长路径，却不是最终的 timing-clean 结构。

##### 源码解析
###### 生成bit流的两个坐标
| 类别 | 主要状态 | 语义 | gap 是否推进 |
| :---: | :---: | :---: | :---: |
| TX 时间坐标 | phase_pos / phase_total / gap_start / gap_end | 当前 phase 的时间位置 | 是 |
| pattern 数据坐标 | phase_pattern / pattern_cursor | 下一颗有效 pattern bit 在哪里 | 否 |
| 任务控制 | running / phase_start_pending | 引擎是否在跑、是否欠 phase-start 事件 | — |






###### Pattern_Cursor
<!-- 这是一张图片，ocr 内容为： -->
![](https://cdn.nlark.com/yuque/0/2026/png/70511384/1787844967929-9c4244bd-ccb3-4b33-a01c-5587e26f9c0c.png)

pattern_cursor bit0 是下一颗有效 pattern bit。127-bit 模式下，它保存旋转后的完整 127-bit 周期；63-bit 模式下，源码把 63-bit pattern 扩展成 127-bit 周期表示，使从任意起点连续读取最多 64 bit 时不需要每个 lane 再做环形地址计算。这样做的本质是“用宽数据窗口换简单 lane 取数”：当前 word 中每个 lane 不必自己做 modulo-63 地址回绕，而可以直接从已对齐的 cursor 中取 bit。





