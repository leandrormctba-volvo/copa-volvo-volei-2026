# ============================================================
# ATUALIZAR FOTOS DO SITE
# 1) Lê as pastas do Google Drive (grupos e finais) e monta a
#    lista de jogos e fotos.
# 2) Grava os dados que o site usa (sem senha) na pasta dados\:
#    - grupos: um arquivo por equipe em dados\
#    - finais: a lista dos jogos em dados\finais.json e um arquivo
#      por jogo em dados\finais\
#    Os rostos das fotos, se já analisados (privado\rostos.json),
#    vão junto, para a busca "Encontrar minhas fotos".
# Rode de novo sempre que colocar fotos novas no Drive.
#
# Arquivos PRIVADOS (ficam só no computador, nunca vão para o GitHub):
#   privado\pasta-drive.txt    -> código da pasta do Drive da 1ª fase (grupos)
#   privado\pasta-finais.txt   -> código da pasta do Drive das finais
# ============================================================
$ErrorActionPreference = "Stop"
$privado = Join-Path $PSScriptRoot "privado"
function Ler-Codigo($arquivo) {
  $caminho = Join-Path $privado $arquivo
  if (Test-Path $caminho) { return (Get-Content -Encoding UTF8 $caminho -TotalCount 1).Trim() }
  return $null
}
$FASES = @(
  @{ fase = "grupos"; pasta = (Ler-Codigo "pasta-drive.txt") },
  @{ fase = "finais"; pasta = (Ler-Codigo "pasta-finais.txt") }
)

function Ler-Pasta($id) {
  $html = (Invoke-WebRequest -UseBasicParsing "https://drive.google.com/embeddedfolderview?id=$id").Content
  $itens = @()
  $ms = [regex]::Matches($html, 'id="entry-([\w-]+)".*?flip-entry-title">([^<]*)<', 'Singleline')
  foreach ($m in $ms) {
    $itens += [pscustomobject]@{ id = $m.Groups[1].Value; nome = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value).Trim() }
  }
  return $itens
}

function Fotos-Da-Pasta($id) {
  $fotos = @()
  foreach ($item in Ler-Pasta $id) {
    if ($item.nome -match '\.(jpe?g|png|webp)$') { $fotos += $item }
    elseif ($item.nome -notmatch '\.\w{2,4}$') { $fotos += Fotos-Da-Pasta $item.id }  # subpasta
  }
  return $fotos
}

# ---------- 1) lista de jogos e fotos de cada fase ----------
$jogos = @()
foreach ($f in $FASES) {
  if (-not $f.pasta) { continue }
  Write-Host "--- $($f.fase) ---"
  $n = 0
  $pastas = Ler-Pasta $f.pasta | Where-Object { $_.nome -notmatch '\.\w{2,4}$' } |
            Sort-Object { [regex]::Replace($_.nome, '\d+', { $args[0].Value.PadLeft(6, '0') }) }
  foreach ($pasta in $pastas) {
    $fotos = Fotos-Da-Pasta $pasta.id | Sort-Object { [regex]::Replace($_.nome, '\d+', { $args[0].Value.PadLeft(6, '0') }) }
    $nome = ($pasta.nome -replace '\s+', ' ').Trim()
    Write-Host "$nome : $($fotos.Count) fotos"
    $jogos += [pscustomobject]@{ fase = $f.fase; n = $n; nome = $nome; fotos = @($fotos | ForEach-Object { $_.id }) }
    $n++
  }
}
[System.IO.File]::WriteAllText((Join-Path $privado "fotos.json"), (ConvertTo-Json -InputObject @($jogos) -Depth 4), (New-Object System.Text.UTF8Encoding $false))

# ---------- 2) equipes (lidas do equipes.js) ----------
function Simplificar($t) {
  $d = $t.Normalize([Text.NormalizationForm]::FormD)
  (($d.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' }) -join '').ToLower()
}
$equipesJs = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "equipes.js"), [Text.Encoding]::UTF8)
$equipes = @()
foreach ($m in [regex]::Matches($equipesJs, 'pasta:\s*"([\w-]+)",\s*palavras:\s*\[([^\]]*)\]')) {
  $palavras = [regex]::Matches($m.Groups[2].Value, '"([^"]+)"') | ForEach-Object { Simplificar $_.Groups[1].Value }
  $equipes += [pscustomobject]@{ pasta = $m.Groups[1].Value; palavras = @($palavras) }
}
function Equipes-Do-Jogo($nome) {
  # equipes citadas no nome do jogo, na ordem em que aparecem
  $s = Simplificar $nome
  $achadas = @()
  foreach ($e in $equipes) {
    $pos = -1
    foreach ($p in $e.palavras) {
      $m = [regex]::Match($s, "\b" + [regex]::Escape($p) + "\b")
      if ($m.Success -and ($pos -lt 0 -or $m.Index -lt $pos)) { $pos = $m.Index }
    }
    if ($pos -ge 0) { $achadas += [pscustomobject]@{ pasta = $e.pasta; pos = $pos } }
  }
  @($achadas | Sort-Object pos | ForEach-Object { $_.pasta })
}

# ---------- rostos (privado\rostos.json, feito pela análise de rostos) ----------
$rostos = $null
$arqRostos = Join-Path $privado "rostos.json"
if (Test-Path $arqRostos) {
  $rostos = @{}
  $obj = [System.IO.File]::ReadAllText($arqRostos, [Text.Encoding]::UTF8) | ConvertFrom-Json
  foreach ($prop in $obj.PSObject.Properties) { $rostos[$prop.Name] = $prop.Value }
  $semRosto = @($jogos | ForEach-Object { $_.fotos } | Where-Object { -not $rostos.ContainsKey($_) }).Count
  Write-Host "Rostos: $($rostos.Count) fotos analisadas; $semRosto fotos ainda sem análise."
}

function Com-Rostos($jogo) {
  $j = [ordered]@{ n = $jogo.n; nome = $jogo.nome; fotos = $jogo.fotos }
  if ($rostos) {
    $r = [ordered]@{}
    foreach ($id in $jogo.fotos) { if ($rostos.ContainsKey($id) -and $rostos[$id]) { $r[$id] = $rostos[$id] } }
    $j.rostos = $r
  }
  return $j
}

# ---------- 3) grava os dados do site (sem senha) ----------
function Gravar($caminho, $objeto) {
  [System.IO.File]::WriteAllText($caminho, (ConvertTo-Json -InputObject $objeto -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding $false))
}
$pastaSaida = Join-Path $PSScriptRoot "dados"
New-Item -ItemType Directory -Force $pastaSaida | Out-Null

# 3a) 1ª fase (grupos): um arquivo por equipe
$grupos = @($jogos | Where-Object { $_.fase -eq "grupos" -and $_.fotos.Count -gt 0 })
foreach ($e in $equipes) {
  $dela = @($grupos | Where-Object { (Equipes-Do-Jogo $_.nome) -contains $e.pasta } | ForEach-Object { Com-Rostos $_ })
  $arq = Join-Path $pastaSaida "$($e.pasta).json"
  Gravar $arq @($dela)
  Write-Host "grupos / $($e.pasta): $($dela.Count) jogos ($([math]::Round((Get-Item $arq).Length / 1024)) KB)"
}

# 3b) finais: lista dos jogos + um arquivo por jogo
$pastaFinais = Join-Path $pastaSaida "finais"
New-Item -ItemType Directory -Force $pastaFinais | Out-Null
Get-ChildItem $pastaFinais -Filter *.json | Remove-Item
$lista = @()
foreach ($jogo in @($jogos | Where-Object { $_.fase -eq "finais" -and $_.fotos.Count -gt 0 })) {
  $times = Equipes-Do-Jogo $jogo.nome
  $s = Simplificar $jogo.nome
  $rotulo = if ($s -match '\bfinal\b' -and $s -notmatch 'semi') { "FINAL" }
            elseif ($s -match 'semi') { "SEMIFINAL" }
            elseif ($s -match '(\d+)') { "JOGO " + [int]$matches[1] }
            else { "JOGO " + ($jogo.n + 1) }
  Gravar (Join-Path $pastaFinais "jogo-$($jogo.n).json") (Com-Rostos $jogo)
  $ordem = if ($rotulo -eq "FINAL") { 999 } elseif ($rotulo -eq "SEMIFINAL") { 900 } elseif ($rotulo -match '(\d+)') { [int]$matches[1] } else { 500 }
  $lista += [ordered]@{ n = $jogo.n; rotulo = $rotulo; times = @($times); qtd = $jogo.fotos.Count; ordem = $ordem }
  Write-Host "finais / $rotulo ($($times -join ' x ')): $($jogo.fotos.Count) fotos"
}
Gravar (Join-Path $pastaSaida "finais.json") @($lista | Sort-Object { $_.ordem })
Write-Host "Pasta dados\ atualizada."
