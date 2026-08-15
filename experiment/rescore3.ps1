# rescore3.ps1 — 用修正后的解析器离线重算第三阶段所有条件（不重新调用 API）
$ErrorActionPreference = 'Stop'

function Get-Coords([string]$content) {
  $t = $content -replace '```[a-zA-Z]*', '' -replace '```', ''
  $t = $t.Trim()
  $arr = $null
  if ($t.StartsWith('[')) { try { $arr = @($t | ConvertFrom-Json) } catch { } }
  if ($null -eq $arr -and $t -match '(?s)\[.*\]') { try { $arr = @($Matches[0] | ConvertFrom-Json) } catch { } }
  $coords = @()
  if ($null -ne $arr) {
    foreach ($c in $arr) {
      if ($c -is [System.Array] -and $c.Count -ge 3) {
        $coords += ,@([int]$c[0], [int]$c[1], [int]$c[2])
      } elseif ($null -ne $c.x -and $null -ne $c.y -and $null -ne $c.z) {
        $coords += ,@([int]$c.x, [int]$c.y, [int]$c.z)
      }
    }
  }
  if ($coords.Count -gt 0) { return $coords }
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
    # 视图标记优先（避免 "行 y=7->0" 被层标记吞掉）
    if ($lt -match '^\s*(TOP|FRONT|SIDE)\s*[:：]?\b') { $cur = $Matches[1].ToUpper(); if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^(正视图|前视图|俯视图|顶视图|侧视图|左视图|右视图)') {
      if ($lt -match '正视图|前视图') { $cur = 'FRONT' }
      elseif ($lt -match '俯视图|顶视图') { $cur = 'TOP' }
      else { $cur = 'SIDE' }
      if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue
    }
    # 层标记：必须是标题风格（行首，可带 #）
    if ($lt -match '^\s*(?:#{1,6}\s*)?y\s*[:=：]?\s*(\d+)') { $cur = "y$([int]$Matches[1])"; if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^[.#S]+$' -and $null -ne $cur) {
      $row = $lt -replace 'S', '#' -replace ' ', ''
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
    $x = [int]$c[0]; $y = [int]$c[1]; $z = [int]$c[2]
    if ($x -ge 0 -and $x -le 7 -and $y -ge 0 -and $y -le 7 -and $z -ge 0 -and $z -le 7) { $set["$x,$y,$z"] = $true }
  }
  return $set
}
function Test-Invariants($pred, [string]$tag) {
  $float = 0
  foreach ($k in $pred.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $y = [int]$p[1]; $z = [int]$p[2]
    if ($y -gt 0 -and -not $pred.ContainsKey("$x,$($y - 1),$z")) { $float++ }
  }
  $floorSet = @{}
  foreach ($k in $pred.Keys) { if ($k -match '^(\d+),0,(\d+)$') { $floorSet["$($Matches[1]),$($Matches[2])"] = $true } }
  # 包围盒与地板实心率
  $minX = 7; $maxX = 0; $minZ = 7; $maxZ = 0
  foreach ($k in $pred.Keys) {
    $p = $k.Split(','); $x = [int]$p[0]; $z = [int]$p[2]
    if ($x -lt $minX) { $minX = $x }; if ($x -gt $maxX) { $maxX = $x }
    if ($z -lt $minZ) { $minZ = $z }; if ($z -gt $maxZ) { $maxZ = $z }
  }
  $bboxArea = ($maxX - $minX + 1) * ($maxZ - $minZ + 1)
  $floorRatio = if ($bboxArea -gt 0) { [math]::Round($floorSet.Count / $bboxArea, 4) } else { 0 }
  # 室内地板实心率：非包围盒边缘的地板格占比（能站进去的实心地面）
  $interiorFloor = 0; $interiorArea = 0
  foreach ($x in ($minX + 1)..($maxX - 1)) { foreach ($z in ($minZ + 1)..($maxZ - 1)) {
    $interiorArea++
    if ($floorSet.ContainsKey("$x,$z")) { $interiorFloor++ }
  } }
  $interiorFloorRatio = if ($interiorArea -gt 0) { [math]::Round($interiorFloor / $interiorArea, 4) } else { 1 }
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
  return @{ tag = $tag; blocks = $pred.Count; float = $float; floorCells = $floorSet.Count; floorRatio = $floorRatio; interiorFloorRatio = $interiorFloorRatio; floorConnected = $floorConnected; pockets = $pockets; hasTall = $hasTall; maxY = $maxY }
}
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
function Score-Set($pred, $gt, [string]$tag) {
  $inter = 0; foreach ($k in $pred.Keys) { if ($gt.ContainsKey($k)) { $inter++ } }
  $union = $gt.Count + $pred.Count - $inter
  $iou = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
  $recall = if ($gt.Count -gt 0) { [math]::Round($inter / $gt.Count, 4) } else { 0 }
  $prec = if ($pred.Count -gt 0) { [math]::Round($inter / $pred.Count, 4) } else { 0 }
  $extra = $pred.Count - $inter
  return @{ tag = $tag; blocks = $pred.Count; gt = $gt.Count; iou = $iou; recall = $recall; precision = $prec; extra = $extra }
}

$run = 'D:\dsh\我的世界增强模式\spatial-probe\run3'
$out = @{}

foreach ($i in 1..2) {
  $tag = "FF-A$i"
  $c = Get-Content "$run\raw-$tag.json" -Raw | ConvertFrom-Json
  $pred = Blocks-FromCoords (Get-Coords $c.choices[0].message.content)
  $out[$tag] = Test-Invariants $pred $tag
}
foreach ($i in 1..2) {
  $tag = "FF-B$i"
  $c = Get-Content "$run\raw-$tag.json" -Raw | ConvertFrom-Json
  $grids = Get-NamedGrids $c.choices[0].message.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Test-Invariants $pred "$tag-f$flip"
    $score = $r.float * 100 + (1 - $r.floorConnected) * 10 + (1 - $r.hasTall) * 10 + $r.blocks
    if ($null -eq $best -or $score -lt $best.score) { $best = @{ r = $r; flip = $flip; score = $score } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip; $r.layers = $grids.Count
  $out[$tag] = $r
}
foreach ($i in 1..2) {
  $tag = "FF-C$i"
  $c = Get-Content "$run\raw-$tag.json" -Raw | ConvertFrom-Json
  $views = Get-NamedGrids $c.choices[0].message.content
  $out[$tag] = Test-ViewConsistency $views $tag
}

$gravInput = @(@(1,1,5), @(1,2,5), @(3,3,3), @(4,4,3), @(6,0,1), @(6,0,2), @(2,2,6), @(5,3,5), @(5,4,5), @(7,6,7))
$gravInSet = Blocks-FromCoords $gravInput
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

foreach ($i in 1..1) {
  $tag = "GRAV-A$i"
  $c = Get-Content "$run\raw-$tag.json" -Raw | ConvertFrom-Json
  $pred = Blocks-FromCoords (Get-Coords $c.choices[0].message.content)
  $out[$tag] = Score-Set $pred $gravGT $tag
}
foreach ($i in 1..1) {
  $tag = "GRAV-B$i"
  $c = Get-Content "$run\raw-$tag.json" -Raw | ConvertFrom-Json
  $grids = Get-NamedGrids $c.choices[0].message.content
  $best = $null
  foreach ($flip in 0..3) {
    $pred = Grids-ToBlocks $grids $true $flip
    $r = Score-Set $pred $gravGT "$tag-f$flip"
    if ($null -eq $best -or $r.iou -gt $best.r.iou) { $best = @{ r = $r; flip = $flip } }
  }
  $r = $best.r; $r.tag = $tag; $r.flip = $best.flip; $r.layers = $grids.Count
  $out[$tag] = $r
}

'=== FF 自由生成（修正解析后） ==='
foreach ($i in 1..2) {
  $r = $out["FF-A$i"]
  "FF-A$i : blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells) floorRatio=$($r.floorRatio) interiorFloor=$($r.interiorFloorRatio) floorConnected=$($r.floorConnected) pockets=$($r.pockets) hasTall=$($r.hasTall) maxY=$($r.maxY)"
}
foreach ($i in 1..2) {
  $r = $out["FF-B$i"]
  "FF-B$i : layers=$($r.layers) blocks=$($r.blocks) float=$($r.float) floor=$($r.floorCells) floorRatio=$($r.floorRatio) interiorFloor=$($r.interiorFloorRatio) floorConnected=$($r.floorConnected) pockets=$($r.pockets) hasTall=$($r.hasTall) maxY=$($r.maxY) flip=$($r.flip)"
}
'=== FF-C 三视图一致性 ==='
foreach ($i in 1..2) {
  $r = $out["FF-C$i"]
  "FF-C$i : cells=($($r.topCells),$($r.frontCells),$($r.sideCells)) viol=($($r.violT),$($r.violF),$($r.violS))"
}
'=== GRAV 重力（修正解析后） ==='
foreach ($i in 1..1) {
  $r = $out["GRAV-A$i"]
  "GRAV-A$i : blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) extra=$($r.extra)"
}
foreach ($i in 1..1) {
  $r = $out["GRAV-B$i"]
  "GRAV-B$i : layers=$($r.layers) blocks=$($r.blocks) iou=$($r.iou) recall=$($r.recall) precision=$($r.precision) extra=$($r.extra) flip=$($r.flip)"
}
