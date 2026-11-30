# Converts Android vector drawables (decoded by apktool) to template SVG image sets for Assets.xcassets.
# Fills and strokes become black (the app tints them); transparent ones are dropped. Clip paths are ignored.
param(
    [Parameter(Mandatory)] [string]$ResDir,
    [Parameter(Mandatory)] [string]$AssetsDir,
    # "sourceName=assetName" pairs
    [Parameter(Mandatory)] [string[]]$Map
)

$ns = 'http://schemas.android.com/apk/res/android'

function Get-Attr($node, $name) { $node.GetAttribute($name, $ns) }

function Is-Visible([string]$color) {
    if (-not $color) { return $false }
    if ($color.StartsWith('@')) { return $true }   # resource colour: some theme colour, keep
    $hex = $color.TrimStart('#')
    if ($hex.Length -eq 8) { return $hex.Substring(0, 2) -ne '00' }
    return $true
}

foreach ($pair in $Map) {
    $source, $asset = $pair.Split('=')
    $file = Get-ChildItem -Path $ResDir -Filter "$source.xml" -Recurse |
        Where-Object { $_.Directory.Name -match '^drawable' -and $_.Directory.Name -notmatch 'night' } |
        Sort-Object { if ($_.Directory.Name -eq 'drawable-anydpi-v24') { 0 } elseif ($_.Directory.Name -eq 'drawable') { 1 } else { 2 } } |
        Select-Object -First 1
    if (-not $file) { Write-Warning "missing: $source"; continue }

    [xml]$doc = Get-Content $file.FullName -Raw
    $vector = $doc.DocumentElement
    $vw = Get-Attr $vector 'viewportWidth'
    $vh = Get-Attr $vector 'viewportHeight'
    $w = (Get-Attr $vector 'width') -replace 'dip|dp', ''
    $h = (Get-Attr $vector 'height') -replace 'dip|dp', ''

    $paths = foreach ($p in $vector.SelectNodes('//path')) {
        $d = Get-Attr $p 'pathData'
        $fill = Get-Attr $p 'fillColor'
        $stroke = Get-Attr $p 'strokeColor'
        $attrs = @("d=""$d""")
        $attrs += if (Is-Visible $fill) { 'fill="#000000"' } else { 'fill="none"' }
        if ((Get-Attr $p 'fillType') -eq 'evenOdd') { $attrs += 'fill-rule="evenodd"' }
        if (Is-Visible $stroke) {
            $attrs += 'stroke="#000000"'
            $sw = Get-Attr $p 'strokeWidth'; if ($sw) { $attrs += "stroke-width=""$sw""" }
            $cap = Get-Attr $p 'strokeLineCap'; if ($cap) { $attrs += "stroke-linecap=""$cap""" }
            $join = Get-Attr $p 'strokeLineJoin'; if ($join) { $attrs += "stroke-linejoin=""$join""" }
        }
        "<path $($attrs -join ' ')/>"
    }

    $svg = "<svg xmlns=""http://www.w3.org/2000/svg"" viewBox=""0 0 $vw $vh"" width=""$w"" height=""$h"">$($paths -join '')</svg>"
    $set = Join-Path $AssetsDir "$asset.imageset"
    New-Item -ItemType Directory -Force $set | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $set "$asset.svg"), $svg, (New-Object System.Text.UTF8Encoding $false))
    $contents = @"
{
  "images": [
    {
      "filename": "$asset.svg",
      "idiom": "universal"
    }
  ],
  "info": {
    "author": "xcode",
    "version": 1
  },
  "properties": {
    "preserves-vector-representation": true,
    "template-rendering-intent": "template"
  }
}
"@
    [System.IO.File]::WriteAllText((Join-Path $set 'Contents.json'), $contents.Replace("`r`n", "`n"), (New-Object System.Text.UTF8Encoding $false))
    "converted $($file.Directory.Name)/$source -> $asset ($($paths.Count) paths)"
}
