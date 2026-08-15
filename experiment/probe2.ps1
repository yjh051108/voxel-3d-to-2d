# probe2.ps1 — 第二阶段：更难任务下的表示法对比
#   ROT-A/ROT-B: 小屋绕 Y 轴按公式 (x,y,z)->(7-z,y,x) 旋转（直接坐标 vs 逐层 2D 变换）
#   ST-A/ST-B:   空心塔 + 螺旋楼梯，无数量提示（直接坐标 vs Y 切片）
#   C2:          小屋+外侧烟囱柱 的三视图一致性
$ErrorActionPreference = 'Stop'
$key = 'sk-9e3e17b42e3648ba83c23cb05564ed0e'
$headers = @{ Authorization = "Bearer $key"; 'Content-Type' = 'application/json' }
$model = 'deepseek-v4-flash'
$base = 'D:\dsh\我的世界增强模式\spatial-probe'
$runDir = Join-Path $base 'run2'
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
      Write-Output "[$tag] OK total_tokens=$($r.usage.total_tokens)"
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

# ---------- 真值构建 ----------
function New-GTHouse {
  $gt = @{}
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,0,$z"] = $true } }
  foreach ($y in 1..2) { foreach ($x in 1..5) { foreach ($z in 1..5) {
    if (($x -eq 1 -or $x -eq 5 -or $z -eq 1 -or $z -eq 5) -and -not ($x -eq 3 -and $z -eq 1)) { $gt["$x,$y,$z"] = $true }
  } } }
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,3,$z"] = $true } }
  return $gt
}
function Rotate-GT($gt) {
  $out = @{}
  foreach ($k in $gt.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]; $z = [int]$p[2]
    $out["$(7 - $z),$y,$x"] = $true
  }
  return $out
}
function New-GTStair {
  $gt = @{}
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,0,$z"] = $true } }
  foreach ($y in 1..6) { foreach ($x in 1..5) { foreach ($z in 1..5) {
    if ($x -eq 1 -or $x -eq 5 -or $z -eq 1 -or $z -eq 5) { $gt["$x,$y,$z"] = $true }
  } } }
  $seq = @(@(2,2), @(4,2), @(4,4), @(2,4))
  foreach ($y in 1..6) { $p = $seq[($y - 1) % 4]; $gt["$($p[0]),$y,$($p[1])"] = $true }
  return $gt
}
function New-GTC2 {
  $gt = New-GTHouse
  foreach ($y in 1..3) { $gt["6,$y,5"] = $true }
  return $gt
}
function New-Views($gt) {
  $views = @{}
  $rows = @()
  foreach ($z in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($y in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['TOP'] = $rows
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($z in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['FRONT'] = $rows
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($z in 0..7) {
      $f = $false; foreach ($x in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['SIDE'] = $rows
  return $views
}
function New-Slices($gt) {
  $slices = @{}
  foreach ($y in 0..7) {
    $rows = @()
    foreach ($z in 7..0) {
      $row = ''
      foreach ($x in 0..7) { $row += if ($gt.ContainsKey("$x,$y,$z")) { '#' } else { '.' } }
      $rows += $row
    }
    $slices["y$y"] = $rows
  }
  return $slices
}

# ---------- 解析（同第一阶段） ----------
function Get-Coords([string]$content) {
  $t = $content -replace '```[a-zA-Z]*', '' -replace '```', ''
  $t = $t.Trim()
  if ($t.StartsWith('[')) { try { return @($t | ConvertFrom-Json) } catch { } }
  if ($t -match '(?s)\[.*\]') { try { return @($Matches[0] | ConvertFrom-Json) } catch { } }
  $coords = @()
  foreach ($line in ($content -split "`r?`n")) {
    if ($line -match '^\s*\[\s*(-?\d+)\s*,\s*(-?\d+)\s*,\s*(-?\d+)\s*\]\s*,?\s*$') {
      $coords += ,@([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    }
  }
  return $coords
}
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
        $z = 7 - $ri; if ($flip -band 1) { $z = $ri }
        for ($ci = 0; $ci -lt 8; $ci++) {
          $x = $ci; if ($flip -band 2) { $x = 7 - $ci }
          if ($rows[$ri][$ci] -eq '#') { $set["$x,$y,$z"] = $true }
        }
      }
    } else {
      $vn = $null
      if ($name -eq 'TOP') { $vn = 'TOP' } elseif ($name -eq 'FRONT') { $vn = 'FRONT' } elseif ($name -eq 'SIDE') { $vn = 'SIDE' } else { continue }
      for ($ri = 0; $ri -lt $rows.Count; $ri++) {
        $a = 7 - $ri; if ($flip -band 1) { $a = $ri }
        for ($ci = 0; $ci -lt 8; $ci++) {
          $b = $ci; if ($flip -band 2) { $b = 7 - $ci }
          if ($rows[$ri][$ci] -eq '#') { $set["$vn,$b,$a"] = $true }
        }
      }
    }
  }
  return $set
}

# ---------- 打分 ----------
function Score-Set($pred, $gt, [string]$tag) {
  $inter = 0; foreach ($k in $pred.Keys) { if ($gt.ContainsKey($k)) { $inter++ } }
  $union = $gt.Count + $pred.Count - $inter
  $iou = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
  $recall = if ($gt.Count -gt 0) { [math]::Round($inter / $gt.Count, 4) } else { 0 }
  $prec = if ($pred.Count -gt 0) { [math]::Round($inter / $pred.Count, 4) } else { 0 }
  $extra = $pred.Count - $inter
  return @{ tag = $tag; blocks = $pred.Count; gt = $gt.Count; iou = $iou; recall = $recall; precision = $prec; extra = $extra }
}

function Score-HouseFeatures($pred, $gt, [string]$doorKey1, [string]$doorKey2) {
  $floorN = 0; $roofN = 0; $wallN = 0
  foreach ($k in $gt.Keys) {
    $p = $k.Split(','); $y = [int]$p[1]
    if ($y -eq 0) { if ($pred.ContainsKey($k)) { $floorN++ } }
    elseif ($y -eq 3) { if ($pred.ContainsKey($k)) { $roofN++ } }
    else { if ($pred.ContainsKey($k)) { $wallN++ } }
  }
  $doorViol = 0
  if ($pred.ContainsKey($doorKey1)) { $doorViol++ }
  if ($pred.ContainsKey($doorKey2)) { $doorViol++ }
  # 空心：真值中不存在的中间层内部格（x2..4,z2..4 在墙层）不得出现
  $hollowViol = 0
  foreach ($k in $pred.Keys) {
    if ($gt.ContainsKey($k)) { continue }
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]; $z = [int]$p[2]
    if ($y -ge 1 -and $y -le 2 -and $x -ge 2 -and $x -le 4 -and $z -ge 2 -and $z -le 4) { $hollowViol++ }
  }
  $floorS = [math]::Round($floorN / 25, 4); $roofS = [math]::Round($roofN / 25, 4)
  $wallS = [math]::Round($wallN / 30, 4); $doorS = [math]::Round((2 - $doorViol) / 2, 4)
  $hollowS = [math]::Round((18 - $hollowViol) / 18, 4)
  $struct = [math]::Round(0.2 * $floorS + 0.2 * $roofS + 0.2 * $wallS + 0.2 * $doorS + 0.2 * $hollowS, 4)
  return @{ floor = $floorS; roof = $roofS; wall = $wallS; door = $doorS; hollow = $hollowS; structure = $struct }
}

function Score-StairFeatures($pred, $gt, $stairSeq) {
  $stairN = 0; $stairCells = @()
  $y = 1
  foreach ($s in $stairSeq) { $k = "$($s[0]),$y,$($s[1])"; $stairCells += $k; if ($pred.ContainsKey($k)) { $stairN++ }; $y++ }
  $hollowViol = 0
  foreach ($k in $pred.Keys) {
    if ($gt.ContainsKey($k)) { continue }
    $p = $k.Split(','); $x = [int]$p[0]; $yy = [int]$p[1]; $z = [int]$p[2]
    if ($yy -ge 1 -and $yy -le 6 -and $x -ge 2 -and $x -le 4 -and $z -ge 2 -and $z -le 4) { $hollowViol++ }
  }
  $stairS = [math]::Round($stairN / 6, 4)
  $hollowS = [math]::Round((48 - $hollowViol) / 48, 4)
  return @{ stairs = $stairS; hollow = $hollowS; stairCells = $stairCells }
}

function Score-ViewsC2($predViews, $gtViews, [string]$tag) {
  $names = @('TOP', 'FRONT', 'SIDE')
  $best = $null
  foreach ($flip in 0..3) {
    $set = Grids-ToBlocks $predViews $false $flip
    $acc = @{}; $tot = 0
    foreach ($n in $names) {
      $gset = @{}
      $r = $gtViews[$n]
      for ($ri = 0; $ri -lt 8; $ri++) { for ($ci = 0; $ci -lt 8; $ci++) {
        if ($r[$ri][$ci] -eq '#') { $gset["$ci,$(7-$ri)"] = $true }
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
  # 烟囱柱: TOP(6,5) 有 且 FRONT(x=6,y=1..3) 全有 且 SIDE(z=5,y=1..3) 全有
  $pillarTop = $t.ContainsKey('6,5')
  $pillarFront = $f.ContainsKey('6,1') -and $f.ContainsKey('6,2') -and $f.ContainsKey('6,3')
  $pillarSide = $s.ContainsKey('5,1') -and $s.ContainsKey('5,2') -and $s.ContainsKey('5,3')
  return @{
    tag = $tag; avg = $best.avg; flip = $best.flip
    top = $best.acc['TOP']; front = $best.acc['FRONT']; side = $best.acc['SIDE']
    violTop = $violT; violFront = $violF; violSide = $violS
    pillarTop = $pillarTop; pillarFront = $pillarFront; pillarSide = $pillarSide
  }
}

# ---------- 提示词 ----------
$sysCoords = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7], y 属于 [0,7]（y 向上）, z 属于 [0,7]。你只输出一个 JSON 数组，不输出任何其他文字、解释或代码块标记。'
$sysGrids = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7]（列，从左到右）, z 属于 [0,7]（行，从上到下递减）, y 属于 [0,7]（层，y 向上）。每一层 y 用一张 8x8 网格表示：每行恰好 8 个字符，'#' 表示该格有方块，'.' 表示空。你只输出网格，不输出任何其他文字。'
$sysViews = '你是体素世界的三视图投影师。世界是 8x8x8 的立方体：x 属于 [0,7], z 属于 [0,7]（水平）, y 属于 [0,7]（向上）。给定立体结构，输出三个正交投影（正投影、无透视）：每个投影是一张 8x8 字符网格，'#' 表示该投影列方向上有至少一个方块，'.' 表示没有。你只输出网格，不输出任何其他文字。'

$userRotA = @'
先按以下规格在 8x8x8 世界中构建一座小屋：
- 占地：x ∈ [1,5], z ∈ [1,5]
- y=0：整个占地铺满（地板，25 格）
- y=1 和 y=2：沿占地边缘建一圈围墙，但南墙（z=1）的 (x=3, z=1) 留门洞——该格在 y=1 和 y=2 都是空的
- y=3：屋顶，整个占地铺满（25 格）
- 屋内（x ∈ [2,4], z ∈ [2,4], y ∈ [1,2]）空心
然后把每个方块按公式变换：(x,y,z) → (7-z, y, x)。
输出变换后全部方块的坐标：只输出一个 JSON 数组，每个元素 [x,y,z]，共 80 个。不要遗漏，不要重复，不要输出其他内容。
'@

$userRotB = @'
先按以下规格在 8x8x8 世界中构建一座小屋：
- 占地：x ∈ [1,5], z ∈ [1,5]
- y=0：整个占地铺满（地板，25 格）
- y=1 和 y=2：沿占地边缘建一圈围墙，但南墙（z=1）的 (x=3, z=1) 留门洞——该格在 y=1 和 y=2 都是空的
- y=3：屋顶，整个占地铺满（25 格）
- 屋内（x ∈ [2,4], z ∈ [2,4], y ∈ [1,2]）空心
然后把整个结构按公式变换：(x,y,z) → (7-z, y, x)。该变换对每一层 y 的 2D 网格等价于：行从上到下编号 r=0..7，列从左到右编号 c=0..7，新网格第 c 列第 r 行的字符 = 旧网格第 (7-r) 列第 c 行的字符。
请按 y=0 到 y=7 的顺序输出变换后的 8 张网格，每张网格前面单独一行写 "y=N:"。
'@

$userStairA = @'
用石头方块建造一座空心塔，精确规格如下：
- 占地：x ∈ [1,5], z ∈ [1,5]
- y=0：整个占地铺满（25 格）
- y=1 到 y=6：沿占地边缘建一圈围墙（每层 16 格），没有屋顶
- 塔内楼梯：塔内 3x3 空间（x ∈ [2,4], z ∈ [2,4]）里，每层放 1 个台阶，台阶位置按层依次是：(2,2)、(4,2)、(4,4)、(2,4)、(2,2)、(4,2)，对应 y=1 到 y=6
- 塔内其余位置（3x3 空间内除台阶外的格子）保持空心
- 其余位置全部为空
输出：只输出一个 JSON 数组，每个元素 [x,y,z]，列出所有方块坐标。不要遗漏，不要重复，不要输出其他内容。
'@

$userStairB = @'
用石头方块建造一座空心塔，规格如下：
- 占地 x ∈ [1,5], z ∈ [1,5]
- y=0 层：占地 25 格全部是 '#'
- y=1 到 y=6 层：占地边缘一圈（16 格）是围墙 '#',没有屋顶
- 塔内楼梯：塔内 3x3（x ∈ [2,4], z ∈ [2,4]）每层 1 个台阶 '#',位置依次：y=1 → (2,2)；y=2 → (4,2)；y=3 → (4,4)；y=4 → (2,4)；y=5 → (2,2)；y=6 → (4,2)
- 塔内其他格子、以及 y=7 层：全部是 '.'
请按 y=0 到 y=7 的顺序输出 8 张网格，每张网格前面单独一行写 "y=N:"。
'@

$userC2 = @'
给定结构（只由石头方块构成，8x8x8 世界）：
- 小屋：占地 x ∈ [1,5], z ∈ [1,5]；y=0 地板铺满；y=1 和 y=2 四周一圈围墙（南墙 z=1 的 x=3 留门洞，该格 y=1,2 为空）；y=3 屋顶铺满；屋内 x ∈ [2,4], z ∈ [2,4], y ∈ [1,2] 空心
- 烟囱柱：小屋东侧紧贴外墙的 (x=6, z=5) 位置，y=1 到 y=3 共三个方块
- 其余位置全部为空
请输出三个正交投影（正投影、无透视），每张 8x8 网格，'#' 表示该投影方向有方块，'.' 表示没有。每张前面单独一行写标记：
- "TOP:" 顶视图——从 +Y 方向向下看，行从上到下对应 z=7 到 z=0，列从左到右对应 x=0 到 x=7
- "FRONT:" 正视图——从 -Z 方向向前看，行从上到下对应 y=7 到 y=0，列从左到右对应 x=0 到 x=7
- "SIDE:" 侧视图——从 -X 方向看，行从上到下对应 y=7 到 y=0，列从左到右对应 z=0 到 z=7
'@

# ---------- 真值 ----------
$GTHouse = New-GTHouse
$GTRot = Rotate-GT $GTHouse
$GTStair = New-GTStair
$GTC2 = New-GTC2
$GTRotSlices = New-Slices $GTRot
$GTStairSlices = New-Slices $GTStair
$GTC2Views = New-Views $GTC2
$stairSeq = @(@(2,2), @(4,2), @(4,4), @(2,4))

$results = @{}

# ROT-A
foreach ($i in 1..2) {
  $tag = "ROT-A$i"
  $m = Invoke-DS $sysCoords $userRotA $tag
  $coords = Get-Coords $m.content
  $pred = @{}
  foreach ($c in $coords) {
    if ($c.Count -ge 3) {
      $x = [int]$c[0]; $y = [int]$c[1]; $z = [int]$c[2]
      if ($x -ge 0 -and $x -le 7 -and $y -ge 0 -and $y -le 7 -and $z -ge 0 -and $z -le 7) { $pred["$x,$y,$z"] = $true }
    }
  }
  $r = Score-Set $pred $GTRot $tag
  $hf = Score-HouseFeatures $pred $GTRot '6,1,3' '6,2,3'
  $r.coords = $coords.Count
  $r.structure = $hf.structure
  $results[$tag] = $r
  Write-Output "[$tag] coords=$($coords.Count) iou=$($r.iou) recall=$($r.recall) struct=$($r.structure)"
}

# ROT-B
foreach ($i in 1..2) {
  $tag = "ROT-B$i"
  $m = Invoke-DS $sysGrids $userRotB $tag
  $grids = Get-NamedGrids $m.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Score-Set $pred $GTRot "$tag-f$flip"
    if ($null -eq $best -or $r.iou -gt $best.r.iou) { $best = @{ r = $r; flip = $flip; pred = $pred } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip
  $hf = Score-HouseFeatures $best.pred $GTRot '6,1,3' '6,2,3'
  $r.layers = $grids.Count
  $r.structure = $hf.structure
  $results[$tag] = $r
  Write-Output "[$tag] layers=$($grids.Count) iou=$($r.iou) recall=$($r.recall) struct=$($r.structure) flip=$($r.flip)"
}

# ST-A
foreach ($i in 1..2) {
  $tag = "ST-A$i"
  $m = Invoke-DS $sysCoords $userStairA $tag
  $coords = Get-Coords $m.content
  $pred = @{}
  foreach ($c in $coords) {
    if ($c.Count -ge 3) {
      $x = [int]$c[0]; $y = [int]$c[1]; $z = [int]$c[2]
      if ($x -ge 0 -and $x -le 7 -and $y -ge 0 -and $y -le 7 -and $z -ge 0 -and $z -le 7) { $pred["$x,$y,$z"] = $true }
    }
  }
  $r = Score-Set $pred $GTStair $tag
  $sf = Score-StairFeatures $pred $GTStair $stairSeq
  $r.coords = $coords.Count
  $r.stairs = $sf.stairs; $r.hollow = $sf.hollow
  $results[$tag] = $r
  Write-Output "[$tag] coords=$($coords.Count) iou=$($r.iou) recall=$($r.recall) stairs=$($sf.stairs) hollow=$($sf.hollow)"
}

# ST-B
foreach ($i in 1..2) {
  $tag = "ST-B$i"
  $m = Invoke-DS $sysGrids $userStairB $tag
  $grids = Get-NamedGrids $m.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Score-Set $pred $GTStair "$tag-f$flip"
    if ($null -eq $best -or $r.iou -gt $best.r.iou) { $best = @{ r = $r; flip = $flip; pred = $pred } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip
  $sf = Score-StairFeatures $best.pred $GTStair $stairSeq
  $r.layers = $grids.Count
  $r.stairs = $sf.stairs; $r.hollow = $sf.hollow
  $results[$tag] = $r
  Write-Output "[$tag] layers=$($grids.Count) iou=$($r.iou) recall=$($r.recall) stairs=$($sf.stairs) hollow=$($sf.hollow) flip=$($r.flip)"
}

# C2
foreach ($i in 1..2) {
  $tag = "C2-$i"
  $m = Invoke-DS $sysViews $userC2 $tag
  $views = Get-NamedGrids $m.content
  $r = Score-ViewsC2 $views $GTC2Views $tag
  $r.rawLen = $m.content.Length
  $results[$tag] = $r
  Write-Output "[$tag] avg=$($r.avg) top=$($r.top) front=$($r.front) side=$($r.side) viol=($($r.violTop),$($r.violFront),$($r.violSide)) pillar=($($r.pillarTop),$($r.pillarFront),$($r.pillarSide))"
}

$results | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path $runDir 'results.json') -Encoding utf8

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('=== ROT 旋转 (公式 (x,y,z)->(7-z,y,x)) ===')
foreach ($i in 1..2) {
  $r = $results["ROT-A$i"]
  [void]$sb.AppendLine("ROT-A$i : coords=$($r.coords) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) struct=$($r.structure) extra=$($r.extra)")
}
foreach ($i in 1..2) {
  $r = $results["ROT-B$i"]
  [void]$sb.AppendLine("ROT-B$i : layers=$($r.layers) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) struct=$($r.structure) extra=$($r.extra) flip=$($r.flip)")
}
[void]$sb.AppendLine('=== ST 空心塔+螺旋楼梯 (无数量提示) ===')
foreach ($i in 1..2) {
  $r = $results["ST-A$i"]
  [void]$sb.AppendLine("ST-A$i : coords=$($r.coords) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) stairs=$($r.stairs) hollow=$($r.hollow) extra=$($r.extra)")
}
foreach ($i in 1..2) {
  $r = $results["ST-B$i"]
  [void]$sb.AppendLine("ST-B$i : layers=$($r.layers) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) stairs=$($r.stairs) hollow=$($r.hollow) extra=$($r.extra) flip=$($r.flip)")
}
[void]$sb.AppendLine('=== C2 小屋+烟囱柱三视图 ===')
foreach ($i in 1..2) {
  $r = $results["C2-$i"]
  [void]$sb.AppendLine("C2-$i : avg=$($r.avg) top=$($r.top) front=$($r.front) side=$($r.side) violTop=$($r.violTop) violFront=$($r.violFront) violSide=$($r.violSide) pillarTop=$($r.pillarTop) pillarFront=$($r.pillarFront) pillarSide=$($r.pillarSide)")
}
$sum = $sb.ToString()
Set-Content -Path (Join-Path $runDir 'summary.txt') -Value $sum -Encoding utf8
Write-Output $sum
Write-Output 'DONE'
