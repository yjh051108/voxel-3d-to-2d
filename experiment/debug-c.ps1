# debug-c.ps1 — 用保存的 raw-C1.json 重算 C 评分，打印每 flip 每视图的中间量
$ErrorActionPreference = 'Stop'

function New-GT {
  $gt = @{}
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,0,$z"] = $true } }
  foreach ($y in 1..2) { foreach ($x in 1..5) { foreach ($z in 1..5) {
    if (($x -eq 1 -or $x -eq 5 -or $z -eq 1 -or $z -eq 5) -and -not ($x -eq 3 -and $z -eq 1)) { $gt["$x,$y,$z"] = $true }
  } } }
  foreach ($x in 1..5) { foreach ($z in 1..5) { $gt["$x,3,$z"] = $true } }
  return $gt
}
$GT = New-GT

function New-GTViews {
  $views = @{}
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
$GTViews = New-GTViews
'--- GT views ---'
foreach ($n in @('TOP','FRONT','SIDE')) { "${n}:"; $GTViews[$n] }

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

$c = Get-Content 'D:\dsh\我的世界增强模式\spatial-probe\run\raw-C1.json' -Raw | ConvertFrom-Json
$content = $c.choices[0].message.content
'--- model grids ---'
$views = Get-NamedGrids $content
foreach ($n in @('TOP','FRONT','SIDE')) { "$n : $($views[$n].Count) rows"; $views[$n] }

foreach ($flip in 0..3) {
  $set = Grids-ToBlocks $views $false $flip
  $line = "flip=$flip "
  foreach ($n in @('TOP','FRONT','SIDE')) {
    $gset = @{}
    $r = $GTViews[$n]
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
    $acc = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
    $line += "$n inter=$inter union=$union acc=$acc pset=$($pset.Count) gset=$($gset.Count) | "
  }
  $line
}
