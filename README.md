# Strata Tuning: Qwen4-35B-A3B UD-IQ4_XS on RX 9070 XT 16GB + 32GB RAM (Windows)

实测可用的 Strata 引擎调优配置。目标：**其他 AI agent 可直接读取本文档，按步骤把配置导入 Strata 并验证生效**，少走弯路。

## 成果（实测）

| 指标 | 数值 |
|---|---|
| decode（预热后） | **94.5 tok/s** |
| decode（长会话高缓存复用，见截图） | **131.1 tok/s**（4.7k tokens / 48.5 s） |
| decode（冷启动/切话题） | 58.6 tok/s |
| 专家 SSD 读盘（decode 路径） | **0**（file tier 0.0 GiB） |
| 专家命中率 | 82.7% → 89.6%（随预热爬升） |
| 上下文 | 131K 实战可用（截图 87.9K/131.1K） |
| 对照：错误配置（副本 0 GiB，专家走 SSD） | 21–43 tok/s，累计读盘 300 GB |

![result1](assets/result-chat.png)

![result2](assets/result-benchmark.png)

## 环境

- **硬件**：AMD RX 9070 XT 16GB / Ryzen 7 9700X / 32GB DDR5 / NVMe / Windows 11
- **软件**：Strata Desktop **0.2.41** + 推理引擎 **0.1.93**（`strata-q4-lite` 组件，HIP 构建）
- **模型**：Qwen4-35B-A3B **UD-IQ4_XS** 档，来源 [SC117/Qwen4-35B-A3B-abliterated-UD-GGUF](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF)（GGUF 双分片，经 Strata 终端转换为 pack + trunk40 + mtp-rt + expert-profile；转换流程见参考的 wiseaser 仓库）

## 文件

- `strata-qwen4-35b-a3b-ud-iq4_xs.json` — 引擎运行配置模板（路径为占位符，见下）
- `check-strata-experts.ps1` — 载入后快检脚本：确认专家是否全部在显存/锁页内存（PASS = 不读 SSD）
- `assets/` — 成果截图

## 导入步骤（agent 按此执行）

1. **确认引擎版本**：查看 `%LOCALAPPDATA%\Strata\components\shapes\q4_lite\engine\` 下的目录名。本文档参数按 **0.1.93** 验证；其他版本先跑 `strata.exe --help` 核对参数存在性。
2. **备份**：若 `%LOCALAPPDATA%\Strata\install\strata-<model>.json` 已存在，先复制一份 `.bak`。
3. **复制配置**：把 `strata-qwen4-35b-a3b-ud-iq4_xs.json` 复制到 `%LOCALAPPDATA%\Strata\install\`。
4. **替换占位符**（全部为绝对路径）：

   | 占位符 | 含义 |
   |---|---|
   | `<PACK_DIR>` | 转换产物 pack 目录（含 tokenizer/、dense.bin） |
   | `<TRUNK_GGUF>` | trunk40-UD-IQ4_XS.gguf（40 层主干） |
   | `<PLE_GGUF>` | 原始分片 `...-00002-of-00002.gguf`（含 PLE n-gram 表） |
   | `<PROFILE_BIN>` | expert-profile-40x256.bin |
   | `<MTP_RT>` | mtp-rt 目录（**必须含 draft_vocab.bin**，缺了 MTP 静默失效） |
   | `<MMPROJ>` | mmproj-BF16.gguf（不用视觉可整段删 `vision` 与 `--vision`） |
   | `<LOG_PATH>` | 日志输出路径 |
   | `<CONTROL_DIR>` | Strata control 目录（cwd） |

5. **重启 Strata Desktop**，在模型列表点启动。Desktop 直接读取该 JSON，界面显示会与之同步。
6. **验证**（关键，见下节）。

## 验证清单（载入后查日志）

日志路径即配置里的 `<LOG_PATH>`。按顺序确认：

```
[OK] strata mtp: draft layer loaded            → MTP 生效
[OK] mapped pinned cache complement ready ... page-locked and mapped
                                               → 专家锁页成功（需"锁定内存页"权限；
                                                 若见 VirtualAlloc error 1314，改用管理员/计划任务启动）
[OK] prefill plan inputs: ... file tier 0.0 GiB → 专家全部在显存/锁页内存，decode 不读 SSD
[OK] resident RAM mode: X GiB ... (no file reads) → 自适应换入换出，无盘读
[WARN] not enough RAM for the expert arena      → 正常（32GB 带桌面的既定结果），只要上面 file tier 0 即可
```

或直接跑 `powershell -ExecutionPolicy Bypass -File check-strata-experts.ps1`，输出 `==> PASS` 即达标。

## 核心参数与依据

```
--expert-cache auto          按空闲显存自动放大专家缓存（实测 4500+ 槽）
--ple-io mmap                Windows 必须；默认 direct I/O 会在第一个 prompt 失败
--kv int8 --max-context 131072 --kv-grow   128K 档 KV 全在显存按需增长
--spec 2 --spec-min-p 0.5    MTP 窗口 2 为实测甜点（4/8 在 16GB 级显存不划算）
--prefill auto               引擎自选 chunk（实测 6144）
--vram-reserve-mib 1536      带显示器的个人机留量（无头服务器用 384）
--host-core last             Windows 专属：host 自旋线程避开 GPU 中断落点，+8~12% decode
--prompt-cache 4 --prompt-cache-tail   32GB 机器别抄 128GB 机器的 16
--conversation-cache-mib 0   必须显式关：引擎会自动开启并从页缓存抢 RAM
--vision + vision.elastic    视觉塔来图才起、空闲 120s 退还显存（白捡 ~600 专家槽）
env STRATA_RAM_KEEP_GIB=4    覆盖系统按 32GB 自动注入的 7GiB 预留（Desktop"全部性能"档对 Qwen4 家族无效）
env STRATA_RESIDENT_HEADROOM_GIB=0   副本余量。不设则 Windows 默认 max(keep,8)=8GiB → 副本归零 → 专家全走 SSD（灾难）
env STRATA_CACHE_MESSAGE_BOUNDARY=1  多轮/agent 场景消息边界存检查点，增量 token 919→20
```

## 32GB 机器的既定取舍（重要认知）

- **全量 pinned arena（20.25 GiB）在带桌面的 32GB 机器上放不下**，引擎自动降级为"锁页 RAM 副本"模式。实测三档：

  | HEADROOM | 锁页副本 | lend 备份 | file tier | 载入后空闲 |
  |---|---|---|---|---|
  | 3 | 9.23 GiB | 122/1412 | 0 | 6.8 GiB |
  | 1 | 10.25 GiB | 754/1412 | 0 | 6.0 GiB |
  | 0（推荐） | 10.61 GiB | 955/1412 | **0** | 5.7 GiB |

- 副本上限由**可用 commit 内存**决定（= 物理内存 + 页面文件 − 各应用承诺量），不是 headroom 参数。想更大：扩页面文件 / 关大内存应用 / 降 keep。
- **0 被引擎当作显式值**（不会回落 8GiB 默认），已实测确认。
- PLE n-gram 大表（11.5 GiB）按设计走 mmap 页缓存，是 32GB 机唯一长期留在 SSD 的大件，代价约 10-20% decode。
- 机器接近空闲（空闲 ≥24.3 GiB）时**无需改配置**，重启自动升级为全量 arena。

## 已验证的坑（勿踩）

1. `--low-ram off` 在 0.1.93 **不存在**（--help 无此项），等价约束 = 不加 `--mmap-experts` + `STRATA_RAM_KEEP_GIB` 显式设置
2. `STRATA_PIN_BY_NEED_SKIP` 不能缩小 arena（arena 是 all-or-nothing 20.25 GiB），别指望它适配内存
3. Desktop 的"留出空间/全部性能"资源档位**对 Qwen4 家族无效**（app 代码跳过），7GiB 注入规则用 env 覆盖
4. 引擎会自动注入 `--kv-resident 32768`（auto KV-spill，换回 ~1 GiB 显存给专家缓存）——正收益，保留
5. 停服务要杀进程树：监听端口的是 python，`strata.exe` 是其子进程（`taskkill /F /T`）
6. 不要加 `--conversation-cache-mib`（32GB 机器明确不要开）；`--batch`、`--ple-io ram`、YaRN 同禁

## 参考

- 模型文件：[huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF)（选 UD-IQ4_XS 档）
- 策略底本：github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks（8GB 卡专机路线，本配置针对 16GB 卡 + 带桌面个人机修正）
- 调优清单：lcz.me/topic/2578（128GB 机器，32GB 需裁剪）
- 同内存档实测：cnblogs.com/atom-of-galaxy/p/23982957
