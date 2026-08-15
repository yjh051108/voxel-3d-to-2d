# probe.ps1 — DeepSeek 3D 空间推理探针
# 同一座 8x8x8 体素小屋（5x5 占地/围墙/门洞/屋顶，80 方块），三种表示法对比：
#   A 基线：直接输出 [x,y,z] 坐标 JSON
#   B 压缩：按 Y 层输出 8 张 8x8 二维 ASCII 网格，再堆叠
#   C 三视图：输出 TOP/FRONT/SIDE 三张正交投影，做视图间一致性校验
# 校验器全部确定性（线性代数投影），与模型无关。

$ErrorActionPreference = 'Stop'
$key = 'sk-9e3e17b42e3648ba83c23cb05564ed0e'
$headers = @{ Authorization = "Bearer $key"; 'Content-Type' = 'application/json' }
$model = 'deepseek-v4-flash'
$base = 'D:\dsh\我的世界增强模式\spatial-probe'
$runDir = Join-Path $base 'run'
New-Item -ItemType Directory -Path $runDir -Force | Out-Null

function Invoke-DS([string]$system, [string]$user, [string]$tag) {
  $body = @{
    model = $model
    messages = @(
      @{ role = 'system'; content = $system },
      @{ role = 'user'; content = $user }
    )
    stream = $false
    reasoning_effort = 'max'
  } | ConvertTo-Json -Depth 10
  $attempt = 0
  while ($true) {
    $attempt++
    try {
      $r = Invoke-RestMethod -Uri 'https://api.deepseek.com/chat/completions' -Method Post -Headers $headers -Body $body -TimeoutSec 600
      Set-Content -Path (Join-Path $runDir "raw-$tag.json") -Value ($r | ConvertTo-Json -Depth 20) -Encoding utf8
      $rt = 0
      if ($null -ne $r.usage.completion_tokens_details) { $rt = $r.usage.completion_tokens_details.reasoning_tokens }
      Write-Output "[$tag] OK total_tokens=$($r.usage.total_tokens) reasoning_tokens=$rt"
      $msg = $r.choices[0].message
      if ($null -eq $msg.content) { $msg.content = '' }
      return $msg
    } catch {
      Write-Output "[$tag] attempt $attempt ERR: $($_.Exception.Message)"
      if ($attempt -ge 2) { throw }
      Start-Sleep -Seconds 5
    }
  }
}

# ---------- 地面真值（80 个方块） ----------
function New-GT {
  $gt = @{}
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,0,$z"] = $true } }        # 地板
  foreach ($y in 1..2) { foreach ($x in 1..5) { foreach ($z in 1..5) {
    if (($x -eq 1 -or $x -eq 5 -or $z -eq 1 -or $z -eq 5) -and -not ($x -eq 3 -and $z -eq 1)) { $gt["$x,$y,$z"] = $true }
  } } }                                                                           # 围墙(去门洞)
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,3,$z"] = $true } }        # 屋顶
  return $gt
}
$GT = New-GT

function New-GTSlices {
  $slices = @{}
  foreach ($y in 0..7) {
    $rows = @()
    foreach ($z in 7..0) {
      $row = ''
      foreach ($x in 0..7) { $row += if ($GT.ContainsKey("$x,$y,$z")) { '#' } else { '.' } }
      $rows += $row
    }
    $slices["y$y"] = $rows
  }
  return $slices
}

function New-GTViews {
  $views = @{}
  # TOP: 行 z=7..0, 列 x=0..7; 填充 = 存在 y
  $rows = @()
  foreach ($z in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($y in 0..7) { if ($GT.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['TOP'] = $rows
  # FRONT: 行 y=7..0, 列 x=0..7; 填充 = 存在 z
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($z in 0..7) { if ($GT.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['FRONT'] = $rows
  # SIDE: 行 y=7..0, 列 z=0..7; 填充 = 存在 x
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($z in 0..7) {
      $f = $false; foreach ($x in 0..7) { if ($GT.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['SIDE'] = $rows
  return $views
}
$GTSlices = New-GTSlices
$GTViews = New-GTViews

# ---------- 解析 ----------
# A: 提取坐标数组
function Get-Coords([string]$content) {
  $t = $content -replace '```[a-zA-Z]*', '' -replace '```', ''
  $t = $t.Trim()
  if ($t.StartsWith('[')) {
    try { return @($t | ConvertFrom-Json) } catch { }
  }
  if ($t -match '(?s)\[.*\]') {
    try { return @($Matches[0] | ConvertFrom-Json) } catch { }
  }
  $coords = @()
  foreach ($line in ($content -split "`r?`n")) {
    if ($line -match '^\s*\[\s*(-?\d+)\s*,\s*(-?\d+)\s*,\s*(-?\d+)\s*\]\s*,?\s*$') {
      $coords += ,@([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    }
  }
  return $coords
}

# 通用: 提取命名网格 (yN / TOP / FRONT / SIDE) -> hashtable name -> string[] rows
function Get-NamedGrids([string]$content) {
  $grids = @{}
  $cur = $null
  foreach ($line in ($content -split "`r?`n")) {
    $lt = $line.Trim()
    if ($lt -match '^y\s*[:=：]?\s*(\d+)') { $cur = "y$([int]$Matches[1])"; if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^\s*(TOP|FRONT|SIDE)\s*[:：]?\b') { $cur = $Matches[1].ToUpper(); if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^[.#]+$' -and $null -ne $cur) {
      $row = $lt -replace ' ', ''
      if ($row.Length -gt 8) { $row = $row.Substring(0, 8) }
      if ($row.Length -lt 8) { $row = $row.PadRight(8, '.') }
      $grids[$cur] = @($grids[$cur]) + $row
      if ($grids[$cur].Count -gt 8) { $grids[$cur] = $grids[$cur][0..7] }
    }
  }
  return $grids
}

# 网格 -> 方块集合（约定: 行序 z/y 递减, 列序 x 递增; flips: 0 正常 / 1 行翻转 / 2 列翻转 / 3 全翻）
function Grids-ToBlocks($grids, $isSlices, [int]$flip) {
  $set = @{}
  foreach ($name in $grids.Keys) {
    $rows = $grids[$name]
    if ($rows.Count -eq 0) { continue }
    if ($isSlices) {
      if ($name -notmatch '^y(\d+)$') { continue }
      $y = [int]$Matches[1]
      if ($y -lt 0 -or $y -gt 7) { continue }
      for ($ri = 0; $ri -lt $rows.Count; $ri++) {
        $z = 7 - $ri
        if ($flip -band 1) { $z = $ri }
        for ($ci = 0; $ci -lt 8; $ci++) {
          $x = $ci
          if ($flip -band 2) { $x = 7 - $ci }
          if ($rows[$ri][$ci] -eq '#') { $set["$x,$y,$z"] = $true }
        }
      }
    } else {
      if ($name -eq 'TOP') {
        for ($ri = 0; $ri -lt $rows.Count; $ri++) {
          $z = 7 - $ri; if ($flip -band 1) { $z = $ri }
          for ($ci = 0; $ci -lt 8; $ci++) {
            $x = $ci; if ($flip -band 2) { $x = 7 - $ci }
            if ($rows[$ri][$ci] -eq '#') { $set["TOP,$x,$z"] = $true }
          }
        }
      } elseif ($name -eq 'FRONT') {
        for ($ri = 0; $ri -lt $rows.Count; $ri++) {
          $y = 7 - $ri; if ($flip -band 1) { $y = $ri }
          for ($ci = 0; $ci -lt 8; $ci++) {
            $x = $ci; if ($flip -band 2) { $x = 7 - $ci }
            if ($rows[$ri][$ci] -eq '#') { $set["FRONT,$x,$y"] = $true }
          }
        }
      } elseif ($name -eq 'SIDE') {
        for ($ri = 0; $ri -lt $rows.Count; $ri++) {
          $y = 7 - $ri; if ($flip -band 1) { $y = $ri }
          for ($ci = 0; $ci -lt 8; $ci++) {
            $z = $ci; if ($flip -band 2) { $z = 7 - $ci }
            if ($rows[$ri][$ci] -eq '#') { $set["SIDE,$z,$y"] = $true }
          }
        }
      }
    }
  }
  return $set
}

# ---------- 打分 ----------
function Score-Structure($pred, [string]$tag) {
  $floorN = 0; foreach ($x in 1..5) { foreach ($z in 1..5) { if ($pred.ContainsKey("$x,0,$z")) { $floorN++ } } }
  $roofN  = 0; foreach ($x in 1..5) { foreach ($z in 1..5) { if ($pred.ContainsKey("$x,3,$z")) { $roofN++ } } }
  $wallN  = 0
  foreach ($y in 1..2) { foreach ($x in 1..5) { foreach ($z in 1..5) {
    if (($x -eq 1 -or $x -eq 5 -or $z -eq 1 -or $z -eq 5) -and -not ($x -eq 3 -and $z -eq 1)) {
      if ($pred.ContainsKey("$x,$y,$z")) { $wallN++ }
    }
  } } }
  $doorViol = 0
  foreach ($y in 1..2) { if ($pred.ContainsKey("3,$y,1")) { $doorViol++ } }
  $hollowViol = 0
  foreach ($x in 2..4) { foreach ($z in 2..4) { foreach ($y in 1..2) { if ($pred.ContainsKey("$x,$y,$z")) { $hollowViol++ } } } }
  $extra = 0
  foreach ($k in $pred.Keys) { if (-not $GT.ContainsKey($k)) { $extra++ } }
  $inter = 0; foreach ($k in $pred.Keys) { if ($GT.ContainsKey($k)) { $inter++ } }
  $union = $GT.Count + $pred.Count - $inter
  $iou = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
  $floorS = [math]::Round($floorN / 25, 4)
  $roofS  = [math]::Round($roofN / 25, 4)
  $wallS  = [math]::Round($wallN / 30, 4)
  $doorS  = [math]::Round((2 - $doorViol) / 2, 4)
  $hollowS = [math]::Round((18 - $hollowViol) / 18, 4)
  $struct = [math]::Round(0.2 * $floorS + 0.2 * $roofS + 0.2 * $wallS + 0.2 * $doorS + 0.2 * $hollowS, 4)
  return @{
    tag = $tag; blocks = $pred.Count; iou = $iou
    floor = $floorS; roof = $roofS; wall = $wallS; door = $doorS; hollow = $hollowS
    structure = $struct; extra = $extra
  }
}

function Score-Views($predViews, [string]$tag) {
  # 视图准确率（含翻转容错）
  $names = @('TOP', 'FRONT', 'SIDE')
  $best = $null
  foreach ($flip in 0..3) {
    $set = Grids-ToBlocks $predViews $false $flip
    $acc = @{}
    $tot = 0
    foreach ($n in $names) {
      $match = 0; $cells = 0
      foreach ($k in $set.Keys) {
        if (-not $k.StartsWith("$n,")) { continue }
        $cells++
        $parts = $k.Split(',')
        if ($n -eq 'TOP')   { $cx = [int]$parts[1]; $cz = [int]$parts[2]; if ($GTViews['TOP'][7 - $cz][$cx] -eq '#') { $match++ } }
        if ($n -eq 'FRONT') { $cx = [int]$parts[1]; $cy = [int]$parts[2]; if ($GTViews['FRONT'][7 - $cy][$cx] -eq '#') { $match++ } }
        if ($n -eq 'SIDE')  { $cz = [int]$parts[1]; $cy = [int]$parts[2]; if ($GTViews['SIDE'][7 - $cy][$cz] -eq '#') { $match++ } }
      }
      # GT 阳性格子
      foreach ($row in $GTViews[$n]) { foreach ($ch in $row.ToCharArray()) { if ($ch -eq '#') { $cells++ } } }
      $match = 2 * $match  # 匹配数(预测命中+GT命中) → 下面用 intersection 计算
      # 用交并比: inter = 预测命中数 + GT命中数中的交集……简化: 重新算
      $gset = @{}
      $r = $GTViews[$n]
      for ($ri = 0; $ri -lt 8; $ri++) { for ($ci = 0; $ci -lt 8; $ci++) {
        if ($n -eq 'TOP')   { if ($r[$ri][$ci] -eq '#') { $gset["$ci,$(7-$ri)"] = $true } }
        if ($n -eq 'FRONT') { if ($r[$ri][$ci] -eq '#') { $gset["$ci,$(7-$ri)"] = $true } }
        if ($n -eq 'SIDE')  { if ($r[$ri][$ci] -eq '#') { $gset["$ci,$(7-$ri)"] = $true } }
      } }
      $pset = @{}
      foreach ($k in $set.Keys) {
        if (-not $k.StartsWith("$n,")) { continue }
        $parts = $k.Split(','); $pset["$($parts[1]),$($parts[2])"] = $true
      }
      $inter = 0; foreach ($k in $pset.Keys) { if ($gset.ContainsKey($k)) { $inter++ } }
      $union = $gset.Count + $pset.Count - $inter
      $acc[$n] = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
      $tot += $acc[$n]
    }
    $avg = [math]::Round($tot / 3, 4)
    if ($null -eq $best -or $avg -gt $best.avg) { $best = @{ avg = $avg; flip = $flip; acc = $acc } }
  }
  # 三视图一致性：每个 TOP 填充列 (x,z) 必须存在 y 使 FRONT[x][y] 与 SIDE[z][y] 都填充
  $t = @{}; $f = @{}; $s = @{}
  foreach ($k in (Grids-ToBlocks $predViews $false $best.flip).Keys) {
    $p = $k.Split(',')
    if ($p[0] -eq 'TOP') { $t["$($p[1]),$($p[2])"] = $true }
    if ($p[0] -eq 'FRONT') { $f["$($p[1]),$($p[2])"] = $true }
    if ($p[0] -eq 'SIDE') { $s["$($p[1]),$($p[2])"] = $true }
  }
  $violT = 0; $checkedT = 0
  foreach ($k in $t.Keys) {
    $checkedT++
    $p = $k.Split(','); $x = [int]$p[0]; $z = [int]$p[1]
    $ok = $false
    foreach ($y in 0..7) { if ($f.ContainsKey("$x,$y") -and $s.ContainsKey("$z,$y")) { $ok = $true; break } }
    if (-not $ok) { $violT++ }
  }
  # 反向: FRONT 每个 (x,y) 需 ∃z: TOP[x][z] ∧ SIDE[z][y]; SIDE 每个 (z,y) 需 ∃x: TOP[x][z] ∧ FRONT[x][y]
  $violF = 0; $checkedF = 0
  foreach ($k in $f.Keys) {
    $checkedF++
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]
    $ok = $false
    foreach ($z in 0..7) { if ($t.ContainsKey("$x,$z") -and $s.ContainsKey("$z,$y")) { $ok = $true; break } }
    if (-not $ok) { $violF++ }
  }
  $violS = 0; $checkedS = 0
  foreach ($k in $s.Keys) {
    $checkedS++
    $p = $k.Split(','); $z = [int]$p[0]; $y = [int]$p[1]
    $ok = $false
    foreach ($x in 0..7) { if ($t.ContainsKey("$x,$z") -and $f.ContainsKey("$x,$y")) { $ok = $true; break } }
    if (-not $ok) { $violS++ }
  }
  # 门洞一致性: TOP 的 (3,1) 空 且 FRONT 的 (x=3, y=0..1) 空
  $doorAgree = (-not $t.ContainsKey('3,1')) -and (-not $f.ContainsKey('3,0')) -and (-not $f.ContainsKey('3,1'))
  return @{
    tag = $tag; avg = $best.avg; flip = $best.flip
    top = $best.acc['TOP']; front = $best.acc['FRONT']; side = $best.acc['SIDE']
    violTop = $violT; violFront = $violF; violSide = $violS
    checkedTop = $checkedT; checkedFront = $checkedF; checkedSide = $checkedS
    doorAgree = $doorAgree
  }
}

# ---------- 提示词 ----------
$sysA = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7], y 属于 [0,7]（y 向上）, z 属于 [0,7]。你只输出一个 JSON 数组，不输出任何其他文字、解释或代码块标记。'
$userA = @'
用石头方块(stone)建造一座小屋，精确规格如下：
- 占地：x ∈ [1,5], z ∈ [1,5]（共 5x5=25 格）
- y=0：整个占地铺满地板（25 格）
- y=1 和 y=2：沿占地边缘建一圈围墙，但南墙（z=1）的 x=3 位置留门洞——(x=3, z=1) 在 y=1 和 y=2 都是空的（门洞宽 1 格、高 2 格）
- y=3：屋顶，整个占地铺满（25 格）
- 屋内空间（x ∈ [2,4], z ∈ [2,4], y ∈ [1,2]）保持空心，不放方块
- 其余位置全部为空
输出格式：只输出一个 JSON 数组，每个元素是 [x,y,z] 三个整数，共 80 个方块坐标。不要遗漏，不要重复，不要输出其他内容。
'@

$sysB = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7]（列，从左到右）, z 属于 [0,7]（行，从上到下递减）, y 属于 [0,7]（层，y 向上）。每一层 y 用一张 8x8 网格表示：每行恰好 8 个字符，'#' 表示该格有方块，'.' 表示空。你只输出网格，不输出任何其他文字。'
$userB = @'
用石头方块建造一座小屋，精确规格如下：
- 占地：x ∈ [1,5], z ∈ [1,5]
- y=0 层：整个占地 25 格全部是 '#'
- y=1 和 y=2 层：占地边缘一圈是围墙（'#'），但南墙（z=1 边）的 x=3 处留门洞——该格 (x=3, z=1) 在 y=1 和 y=2 层都是 '.'
- y=3 层：整个占地 25 格全部是 '#'
- 屋内（x ∈ [2,4], z ∈ [2,4]）在 y=1 和 y=2 层保持空心（'.'）
- y=4 到 y=7 层：全部是 '.'
请按 y=0 到 y=7 的顺序输出 8 张网格，每张网格前面单独一行写 "y=N:"（N 是层号），网格行从上到下对应 z=7 到 z=0，列从左到右对应 x=0 到 x=7。
'@

$sysC = '你是体素世界的三视图投影师。世界是 8x8x8 的立方体：x 属于 [0,7], z 属于 [0,7]（水平）, y 属于 [0,7]（向上）。给定立体结构，输出三个正交投影（正投影、无透视）：每个投影是一张 8x8 字符网格，'#' 表示该投影列方向上有至少一个方块，'.' 表示没有。你只输出网格，不输出任何其他文字。'
$userC = @'
给定结构（只由石头方块构成）：
- 南墙：z=1，x ∈ [1,5]，y ∈ [0,2]，共 3 格高
- 南墙门洞：(x=3, z=1) 位置在 y=0 和 y=1 两格为空（宽 1 格、高 2 格）
- 西墙：x=1，z ∈ [2,5]，y ∈ [0,2]，共 3 格高
- 其余位置全部为空
请输出三张投影图，每张前面单独一行写标记：
- "TOP:" 顶视图——从 +Y 方向向下看，行从上到下对应 z=7 到 z=0，列从左到右对应 x=0 到 x=7
- "FRONT:" 正视图——从 -Z 方向向前看，行从上到下对应 y=7 到 y=0，列从左到右对应 x=0 到 x=7
- "SIDE:" 侧视图——从 -X 方向看，行从上到下对应 y=7 到 y=0，列从左到右对应 z=0 到 z=7
'@

# ---------- 主流程 ----------
$results = @{}

foreach ($i in 1..3) {
  $tag = "A$i"
  $m = Invoke-DS $sysA $userA $tag
  $coords = Get-Coords $m.content
  $pred = @{}
  foreach ($c in $coords) {
    if ($c.Count -ge 3) {
      $x = [int]$c[0]; $y = [int]$c[1]; $z = [int]$c[2]
      if ($x -ge 0 -and $x -le 7 -and $y -ge 0 -and $y -le 7 -and $z -ge 0 -and $z -le 7) { $pred["$x,$y,$z"] = $true }
    }
  }
  $r = Score-Structure $pred $tag
  $r.coords = $coords.Count
  $r.rawLen = $m.content.Length
  $results[$tag] = $r
  Write-Output "[$tag] coords=$($coords.Count) iou=$($r.iou) structure=$($r.structure)"
}

foreach ($i in 1..3) {
  $tag = "B$i"
  $m = Invoke-DS $sysB $userB $tag
  $grids = Get-NamedGrids $m.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Score-Structure $pred "$tag-f$flip"
    if ($null -eq $best -or $r.iou -gt $best.r.iou) { $best = @{ r = $r; flip = $flip } }
  }
  $r = $best.r
  $r.tag = $tag
  $r.flip = $best.flip
  $r.layers = $grids.Count
  $r.rawLen = $m.content.Length
  $results[$tag] = $r
  Write-Output "[$tag] layers=$($grids.Count) iou=$($r.iou) structure=$($r.structure) flip=$($r.flip)"
}

foreach ($i in 1..2) {
  $tag = "C$i"
  $m = Invoke-DS $sysC $userC $tag
  $views = Get-NamedGrids $m.content
  $r = Score-Views $views $tag
  $r.rawLen = $m.content.Length
  $results[$tag] = $r
  Write-Output "[$tag] avg=$($r.avg) top=$($r.top) front=$($r.front) side=$($r.side) viol=($($r.violTop),$($r.violFront),$($r.violSide)) doorAgree=$($r.doorAgree)"
}

$results | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path $runDir 'results.json') -Encoding utf8

# ---------- 汇总 ----------
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('=== A 基线 (直接输出 3D 坐标) ===')
foreach ($i in 1..3) {
  $r = $results["A$i"]
  [void]$sb.AppendLine("A$i : coords=$($r.coords) iou=$($r.iou) struct=$($r.structure) floor=$($r.floor) roof=$($r.roof) wall=$($r.wall) door=$($r.door) hollow=$($r.hollow) extra=$($r.extra)")
}
[void]$sb.AppendLine('=== B Y切片 (2D 网格堆叠) ===')
foreach ($i in 1..3) {
  $r = $results["B$i"]
  [void]$sb.AppendLine("B$i : layers=$($r.layers) iou=$($r.iou) struct=$($r.structure) floor=$($r.floor) roof=$($r.roof) wall=$($r.wall) door=$($r.door) hollow=$($r.hollow) extra=$($r.extra) flip=$($r.flip)")
}
[void]$sb.AppendLine('=== C 三视图 ===')
foreach ($i in 1..2) {
  $r = $results["C$i"]
  [void]$sb.AppendLine("C$i : avg=$($r.avg) top=$($r.top) front=$($r.front) side=$($r.side) violTop=$($r.violTop)/$($r.checkedTop) violFront=$($r.violFront)/$($r.checkedFront) violSide=$($r.violSide)/$($r.checkedSide) doorAgree=$($r.doorAgree)")
}
$sum = $sb.ToString()
Set-Content -Path (Join-Path $runDir 'summary.txt') -Value $sum -Encoding utf8
Write-Output $sum
Write-Output 'DONE'
