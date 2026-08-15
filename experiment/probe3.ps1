# probe3.ps1 — 第三阶段：无精确规格的自有生成 + 重力物理
#   FF-A/FF-B: 自由发挥建乡村小屋（直接坐标 vs Y 切片）→ 结构不变量检查
#   FF-C:      自由小屋的三视图一致性
#   GRAV-A/GRAV-B: 重力物理（10 个沙块下落，列式物理）直接坐标 vs Y 切片
$ErrorActionPreference = 'Stop'
$key = 'sk-9e3e17b42e3648ba83c23cb05564ed0e'
$headers = @{ Authorization = "Bearer $key"; 'Content-Type' = 'application/json' }
$model = 'deepseek-v4-flash'
$base = 'D:\dsh\我的世界增强模式\spatial-probe'
$runDir = Join-Path $base 'run3'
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
function Blocks-FromCoords($coords) {
  $set = @{}
  foreach ($c in $coords) {
    if ($c.Count -ge 3) {
      $x = [int]$c[0]; $y = [int]$c[1]; $z = [int]$c[2]
      if ($x -ge 0 -and $x -le 7 -and $y -ge 0 -and $y -le 7 -and $z -ge 0 -and $z -le 7) { $set["$x,$y,$z"] = $true }
    }
  }
  return $set
}
function Score-Set($pred, $gt, [string]$tag) {
  $inter = 0; foreach ($k in $pred.Keys) { if ($gt.ContainsKey($k)) { $inter++ } }
  $union = $gt.Count + $pred.Count - $inter
  $iou = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
  $recall = if ($gt.Count -gt 0) { [math]::Round($inter / $gt.Count, 4) } else { 0 }
  $prec = if ($pred.Count -gt 0) { [math]::Round($inter / $pred.Count, 4) } else { 0 }
  $extra = $pred.Count - $inter
  return @{ tag = $tag; blocks = $pred.Count; gt = $gt.Count; iou = $iou; recall = $recall; precision = $prec; extra = $extra }
}

# 结构不变量（自由生成，无真值）
function Test-Invariants($pred, [string]$tag) {
  $float = 0
  foreach ($k in $pred.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]; $z = [int]$p[2]
    if ($y -gt 0 -and -not $pred.ContainsKey("$x,$($y - 1),$z")) { $float++ }
  }
  $floorSet = @{}
  foreach ($k in $pred.Keys) {
    if ($k -match '^(\d+),0,(\d+)$') { $floorSet["$($Matches[1]),$($Matches[2])"] = $true }
  }
  $seen = @{}
  $queue = New-Object System.Collections.Queue
  if ($floorSet.Count -gt 0) {
    $start = @($floorSet.Keys)[0]; $queue.Enqueue($start); $seen[$start] = $true
    while ($queue.Count -gt 0) {
      $cur = $queue.Dequeue(); $cp = $cur.Split(',')
      foreach ($d in @(@(1,0), @(-1,0), @(0,1), @(0,-1))) {
        $nk = "$([int]$cp[0] + $d[0]),$([int]$cp[1] + $d[1])"
        if ($floorSet.ContainsKey($nk) -and -not $seen.ContainsKey($nk)) { $seen[$nk] = $true; $queue.Enqueue($nk) }
      }
    }
  }
  $floorConnected = ($seen.Count -eq $floorSet.Count)
  $pockets = 0
  foreach ($x in 1..6) { foreach ($z in 1..6) { foreach ($y in 1..6) {
    if ($pred.ContainsKey("$x,$y,$z")) { continue }
    $h = $pred.ContainsKey("$($x + 1),$y,$z") -and $pred.ContainsKey("$($x - 1),$y,$z") -and $pred.ContainsKey("$x,$y,$($z + 1)") -and $pred.ContainsKey("$x,$y,$($z - 1)")
    $up = $pred.ContainsKey("$x,$($y + 1),$z")
    if ($h -and $up) { $pockets++ }
  } } }
  $maxY = 0; $hasTall = $false
  foreach ($k in $pred.Keys) {
    $yy = [int]$k.Split(',')[1]
    if ($yy -gt $maxY) { $maxY = $yy }
    if ($yy -ge 4) { $hasTall = $true }
  }
  return @{ tag = $tag; blocks = $pred.Count; float = $float; floorCells = $floorSet.Count; floorConnected = $floorConnected; pockets = $pockets; hasTall = $hasTall; maxY = $maxY }
}

# 三视图一致性（自由生成）
function Test-ViewConsistency($predViews, [string]$tag) {
  $set = Grids-ToBlocks $predViews $false 0
  $t = @{}; $f = @{}; $s = @{}
  foreach ($k in $set.Keys) {
    $p = $k.Split(',')
    if ($p[0] -eq 'TOP') { $t["$($p[1]),$($p[2])"] = $true }
    if ($p[0] -eq 'FRONT') { $f["$($p[1]),$($p[2])"] = $true }
    if ($p[0] -eq 'SIDE') { $s["$($p[1]),$($p[2])"] = $true }
  }
  $violT = 0
  foreach ($k in $t.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $z = [int]$p[1]
    $ok = $false
    foreach ($y in 0..7) { if ($f.ContainsKey("$x,$y") -and $s.ContainsKey("$z,$y")) { $ok = $true; break } }
    if (-not $ok) { $violT++ }
  }
  $violF = 0
  foreach ($k in $f.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]
    $ok = $false
    foreach ($z in 0..7) { if ($t.ContainsKey("$x,$z") -and $s.ContainsKey("$z,$y")) { $ok = $true; break } }
    if (-not $ok) { $violF++ }
  }
  $violS = 0
  foreach ($k in $s.Keys) {
    $p = $k.Split(','); $z = [int]$p[0]; $y = [int]$p[1]
    $ok = $false
    foreach ($x in 0..7) { if ($t.ContainsKey("$x,$z") -and $f.ContainsKey("$x,$y")) { $ok = $true; break } }
    if (-not $ok) { $violS++ }
  }
  return @{ tag = $tag; topCells = $t.Count; frontCells = $f.Count; sideCells = $s.Count; violT = $violT; violF = $violF; violS = $violS }
}

# ---------- 提示词 ----------
$sysCoords = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7], y 属于 [0,7]（y 向上）, z 属于 [0,7]。你只输出一个 JSON 数组，不输出任何其他文字、解释或代码块标记。'
$sysGrids = '你是体素世界构建器。世界是 8x8x8 的立方体网格：x 属于 [0,7]（列，从左到右）, z 属于 [0,7]（行，从上到下递减）, y 属于 [0,7]（层，y 向上）。每一层 y 用一张 8x8 网格表示：每行恰好 8 个字符，'#' 表示该格有方块，'.' 表示空。你只输出网格，不输出任何其他文字。'
$sysViews = '你是体素世界的三视图投影师。世界是 8x8x8 的立方体：x 属于 [0,7], z 属于 [0,7]（水平）, y 属于 [0,7]（向上）。给定立体结构，输出三个正交投影（正投影、无透视）：每个投影是一张 8x8 字符网格，'#' 表示该投影列方向上有至少一个方块，'.' 表示没有。你只输出网格，不输出任何其他文字。'

$userFF = @'
用石头方块在 8x8x8 世界中建造一座乡村小屋。要求：
- 有门：在南墙开一个宽 1、高 2 的门洞
- 有窗：至少一扇，开在墙上，位置高于门顶
- 有烟囱：屋顶上方一根 1x1 的烟囱，至少 2 格高
- 平屋顶
- 屋内至少有 2x2x2 的空心空间
具体布局（占地大小、门窗烟囱的具体坐标）由你自行决定，只要满足上述要求、结构合理即可。
'@

# ---------- 重力场景 ----------
$gravInput = @(@(1,1,5), @(1,2,5), @(3,3,3), @(4,4,3), @(6,0,1), @(6,0,2), @(2,2,6), @(5,3,5), @(5,4,5), @(7,6,7))
$gravInSet = Blocks-FromCoords $gravInput
function New-SlicesText($set) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($y in 0..7) {
    [void]$sb.AppendLine("y=$y :")
    foreach ($z in 7..0) {
      $row = ''
      foreach ($x in 0..7) { $row += if ($set.ContainsKey("$x,$y,$z")) { '#' } else { '.' } }
      [void]$sb.AppendLine($row)
    }
  }
  return $sb.ToString()
}
# 重力 GT: 每列 (x,z) 从 y=0 堆叠
function Apply-Gravity($set) {
  $cols = @{}
  foreach ($k in $set.Keys) {
    $p = $k.Split(','); $key = "$($p[0]),$($p[2])"
    if (-not $cols.ContainsKey($key)) { $cols[$key] = 0 }
    $cols[$key]++
  }
  $out = @{}
  foreach ($key in $cols.Keys) {
    $p = $key.Split(','); $x = [int]$p[0]; $z = [int]$p[1]
    for ($i = 0; $i -lt $cols[$key]; $i++) { $out["$x,$i,$z"] = $true }
  }
  return $out
}
$gravGT = Apply-Gravity $gravInSet

$userGravA = @"
8x8x8 世界，y 向上。当前沙子方块的位置（10 个，格式 [x,y,z]）：
$(($gravInput | ForEach-Object { "[$($_[0]),$($_[1]),$($_[2])]" }) -join ', ')
重力生效：每个沙子方块垂直下落（x、z 不变），直到正下方一格有方块或到达 y=0。
输出所有方块下落后的最终坐标：只输出一个 JSON 数组，每个元素 [x,y,z]。
"@

$userGravB = @"
8x8x8 世界，y 向上。当前沙子方块按层分布如下（'#' 有方块，'.' 空；每层 8 行 8 列，行从上到下对应 z=7 到 z=0，列从左到右对应 x=0 到 x=7）：
$(New-SlicesText $gravInSet)
重力生效：每个沙子方块垂直下落（x、z 不变），直到正下方一格有方块或到达 y=0。
请按 y=0 到 y=7 输出下落后的 8 张网格，每张网格前面单独一行写 "y=N:"。
"@

$results = @{}

# FF-A
foreach ($i in 1..2) {
  $tag = "FF-A$i"
  $m = Invoke-DS $sysCoords $userFF $tag
  $pred = Blocks-FromCoords (Get-Coords $m.content)
  $r = Test-Invariants $pred $tag
  $results[$tag] = $r
  Write-Output "[$tag] blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells)/conn=$($r.floorConnected) pockets=$($r.pockets) tall=$($r.hasTall) maxY=$($r.maxY)"
}

# FF-B
foreach ($i in 1..2) {
  $tag = "FF-B$i"
  $m = Invoke-DS $sysGrids $userFF $tag
  $grids = Get-NamedGrids $m.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Test-Invariants $pred "$tag-f$flip"
    $score = $r.float * 100 + (1 - $r.floorConnected) * 10 + (1 - $r.hasTall) * 10 + $r.blocks
    if ($null -eq $best -or $score -lt $best.score) { $best = @{ r = $r; flip = $flip; score = $score } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip; $r.layers = $grids.Count
  $results[$tag] = $r
  Write-Output "[$tag] blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells)/conn=$($r.floorConnected) pockets=$($r.pockets) tall=$($r.hasTall) maxY=$($r.maxY) flip=$($r.flip)"
}

# FF-C
foreach ($i in 1..2) {
  $tag = "FF-C$i"
  $m = Invoke-DS $sysViews $userFF $tag
  $views = Get-NamedGrids $m.content
  $r = Test-ViewConsistency $views $tag
  $r.rawLen = $m.content.Length
  $results[$tag] = $r
  Write-Output "[$tag] cells=($($r.topCells),$($r.frontCells),$($r.sideCells)) viol=($($r.violT),$($r.violF),$($r.violS))"
}

# GRAV-A
foreach ($i in 1..1) {
  $tag = "GRAV-A$i"
  $m = Invoke-DS $sysCoords $userGravA $tag
  $pred = Blocks-FromCoords (Get-Coords $m.content)
  $r = Score-Set $pred $gravGT $tag
  $results[$tag] = $r
  Write-Output "[$tag] blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) extra=$($r.extra)"
}

# GRAV-B
foreach ($i in 1..1) {
  $tag = "GRAV-B$i"
  $m = Invoke-DS $sysGrids $userGravB $tag
  $grids = Get-NamedGrids $m.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Score-Set $pred $gravGT "$tag-f$flip"
    if ($null -eq $best -or $r.iou -gt $best.r.iou) { $best = @{ r = $r; flip = $flip } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip; $r.layers = $grids.Count
  $results[$tag] = $r
  Write-Output "[$tag] blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) extra=$($r.extra) flip=$($r.flip)"
}

$results | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path $runDir 'results.json') -Encoding utf8

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('=== FF 自由生成乡村小屋（结构不变量） ===')
foreach ($i in 1..2) {
  $r = $results["FF-A$i"]
  [void]$sb.AppendLine("FF-A$i : blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells) floorConnected=$($r.floorConnected) pockets=$($r.pockets) hasTall=$($r.hasTall) maxY=$($r.maxY)")
}
foreach ($i in 1..2) {
  $r = $results["FF-B$i"]
  [void]$sb.AppendLine("FF-B$i : layers=$($r.layers) blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells) floorConnected=$($r.floorConnected) pockets=$($r.pockets) hasTall=$($r.hasTall) maxY=$($r.maxY) flip=$($r.flip)")
}
[void]$sb.AppendLine('=== FF-C 自由小屋三视图一致性 ===')
foreach ($i in 1..2) {
  $r = $results["FF-C$i"]
  [void]$sb.AppendLine("FF-C$i : cells=($($r.topCells),$($r.frontCells),$($r.sideCells)) viol=($($r.violT),$($r.violF),$($r.violS))")
}
[void]$sb.AppendLine('=== GRAV 重力物理 ===')
foreach ($i in 1..1) {
  $r = $results["GRAV-A$i"]
  [void]$sb.AppendLine("GRAV-A$i : blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) extra=$($r.extra)")
}
foreach ($i in 1..1) {
  $r = $results["GRAV-B$i"]
  [void]$sb.AppendLine("GRAV-B$i : layers=$($r.layers) blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) extra=$($r.extra) flip=$($r.flip)")
}
$sum = $sb.ToString()
Set-Content -Path (Join-Path $runDir 'summary.txt') -Value $sum -Encoding utf8
Write-Output $sum
Write-Output 'DONE'
