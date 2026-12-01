# ============================================================
# ATUALIZAR FOTOS DO SITE
# 1) Lê a pasta do Google Drive e monta a lista de jogos e fotos.
# 2) Tranca (criptografa) a lista de cada equipe com a senha dela
#    e grava um arquivo por equipe na pasta protegido\ (pública,
#    mas só abre com a senha). Os rostos das fotos, se já
#    analisados (privado\rostos.json), vão trancados junto.
# Rode de novo sempre que colocar fotos novas no Drive ou trocar
# alguma senha.
#
# Arquivos PRIVADOS (ficam só no computador, nunca vão para o GitHub):
#   privado\pasta-drive.txt    -> código da pasta do Google Drive
#   privado\senhas-equipes.txt -> uma linha por equipe:  volvo = senha
# ============================================================
$ErrorActionPreference = "Stop"
$privado = Join-Path $PSScriptRoot "privado"
$PASTA_DRIVE = (Get-Content -Encoding UTF8 (Join-Path $privado "pasta-drive.txt") -TotalCount 1).Trim()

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

# ---------- 1) lista de jogos e fotos ----------
$jogos = @()
$n = 0
foreach ($pasta in Ler-Pasta $PASTA_DRIVE) {
  if ($pasta.nome -match '\.\w{2,4}$') { continue }
  $fotos = Fotos-Da-Pasta $pasta.id | Sort-Object { [regex]::Replace($_.nome, '\d+', { $args[0].Value.PadLeft(6, '0') }) }
  $nome = ($pasta.nome -replace '\s+', ' ').Trim()
  Write-Host "$nome : $($fotos.Count) fotos"
  $jogos += [pscustomobject]@{ n = $n; nome = $nome; fotos = @($fotos | ForEach-Object { $_.id }) }
  $n++
}
[System.IO.File]::WriteAllText((Join-Path $privado "fotos.json"), ($jogos | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))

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

# ---------- 3) senhas (cria senhas novas se o arquivo não existir) ----------
$arqSenhas = Join-Path $privado "senhas-equipes.txt"
if (-not (Test-Path $arqSenhas)) {
  $palavrasSenha = "saque","bloqueio","cortada","manchete","levantada","ataque","defesa","rede","libero","quadra"
  $rnd = New-Object System.Random
  $linhas = @("# Senhas das equipes - Copa Volvo de Volei 2026", "# Para trocar: edite a senha e rode atualizar-fotos.ps1 de novo.")
  foreach ($e in $equipes) { $linhas += "$($e.pasta) = $($palavrasSenha[$rnd.Next($palavrasSenha.Count)])$($rnd.Next(1000, 9999))" }
  [System.IO.File]::WriteAllLines($arqSenhas, $linhas, (New-Object System.Text.UTF8Encoding $false))
  Write-Host "Senhas novas criadas em privado\senhas-equipes.txt"
}
$senhas = @{}
foreach ($l in Get-Content -Encoding UTF8 $arqSenhas) {
  if ($l -match '^\s*([\w-]+)\s*=\s*(.+?)\s*$') { $senhas[$matches[1]] = $matches[2] }
}

# ---------- rostos (privado\rostos.json, feito pela análise de rostos) ----------
$rostos = $null
$arqRostos = Join-Path $privado "rostos.json"
if (Test-Path $arqRostos) {
  $rostos = @{}
  $obj = [System.IO.File]::ReadAllText($arqRostos, [Text.Encoding]::UTF8) | ConvertFrom-Json
  foreach ($prop in $obj.PSObject.Properties) { $rostos[$prop.Name] = $prop.Value }
  $semRosto = @($jogos | ForEach-Object { $_.fotos } | Where-Object { -not $rostos.ContainsKey($_) }).Count
  Write-Host "Rostos: $($rostos.Count) fotos analisadas; $semRosto fotos novas ainda sem análise."
}

# ---------- 4) tranca a lista de cada equipe com a senha dela ----------
# PBKDF2-SHA256 (150 mil voltas) + AES-256-CBC; o site abre com a mesma senha.
$ITER = 150000
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$pastaSaida = Join-Path $PSScriptRoot "protegido"
New-Item -ItemType Directory -Force $pastaSaida | Out-Null
foreach ($e in $equipes) {
  if (-not $senhas.ContainsKey($e.pasta)) { throw "Falta a senha da equipe '$($e.pasta)' em privado\senhas-equipes.txt" }
  $dela = @($jogos | Where-Object {
    $s = Simplificar $_.nome
    $achou = $false
    foreach ($p in $e.palavras) { if ($s -match ("\b" + [regex]::Escape($p) + "\b")) { $achou = $true } }
    $achou -and $_.fotos.Count -gt 0
  })
  # junta os rostos de cada foto (gerados pela análise de rostos), se existirem
  $comRostos = @($dela | ForEach-Object {
    $j = [ordered]@{ n = $_.n; nome = $_.nome; fotos = $_.fotos }
    if ($rostos) {
      $r = [ordered]@{}
      foreach ($id in $_.fotos) { if ($rostos.ContainsKey($id) -and $rostos[$id]) { $r[$id] = $rostos[$id] } }
      $j.rostos = $r
    }
    $j
  })
  $texto = ConvertTo-Json -InputObject @($comRostos) -Depth 5 -Compress
  $sal = New-Object byte[] 16; $rng.GetBytes($sal)
  $iv = New-Object byte[] 16; $rng.GetBytes($iv)
  $senha = [Text.Encoding]::UTF8.GetBytes($senhas[$e.pasta].Trim().ToLower())
  $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($senha, $sal, $ITER, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
  $aes = [System.Security.Cryptography.Aes]::Create()
  $aes.Key = $kdf.GetBytes(32); $aes.IV = $iv
  $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
  $bytes = [Text.Encoding]::UTF8.GetBytes($texto)
  $cifrado = $aes.CreateEncryptor().TransformFinalBlock($bytes, 0, $bytes.Length)
  # um arquivo por equipe: o celular só baixa o da equipe aberta
  $json = [ordered]@{ iter = $ITER; sal = [Convert]::ToBase64String($sal); iv = [Convert]::ToBase64String($iv); dados = [Convert]::ToBase64String($cifrado) } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText((Join-Path $pastaSaida "$($e.pasta).json"), $json, (New-Object System.Text.UTF8Encoding $false))
  Write-Host "$($e.pasta): $($dela.Count) jogos trancados ($([math]::Round($json.Length / 1024)) KB)"
}
Write-Host "Pasta protegido\ atualizada."
