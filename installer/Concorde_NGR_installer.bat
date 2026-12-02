@echo off
rem ============================================================================
rem  Concorde NGR - installation / mise a jour / desinstallation depuis GitHub
rem  Concorde NGR - install / update / uninstall from GitHub
rem  Ne telecharge que les fichiers qui ont change (manifeste SHA-256 de la version).
rem  Downloads only the files that changed (SHA-256 manifest of the version).
rem  Depot : https://github.com/pierreromi/Concorde-NGR
rem  Tests : NGR_XP = dossier X-Plane de test ; NGR_SOURCE = depot local au lieu d'Internet ; NGR_TAG = version imposee
rem ============================================================================
setlocal
title Concorde NGR
set "NGR_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:NGR_SELF); $i=$s.IndexOf('#'+'#PS'+'#'); if($i -lt 0){'script illisible / unreadable'; exit 1}; iex $s.Substring($i)"
echo.
pause
endlocal
exit /b 0
##PS#
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
$DEPOT = 'https://raw.githubusercontent.com/pierreromi/Concorde-NGR'
$HERE = Split-Path -Parent $env:NGR_SELF
$DOCS = Join-Path $HERE 'Concorde_NGR_documents'
$TMPD = Join-Path $env:TEMP 'Concorde_NGR_installer'
$LAT = [Text.Encoding]::GetEncoding(28591)
$script:L = 'FR'

# ---------------------------------------------------------------- outils
function T([string]$fr, [string]$en) { if ($script:L -eq 'EN') { $en } else { $fr } }
function Msg([string]$fr, [string]$en) { Write-Host (T $fr $en) }
function Err([string]$fr, [string]$en) { Write-Host (T $fr $en) -ForegroundColor Red }
function Ok([string]$fr, [string]$en) { Write-Host (T $fr $en) -ForegroundColor Green }
function Ask([string]$fr, [string]$en) {
    $r = Read-Host ((T $fr $en) + (T ' [O/N]' ' [Y/N]'))
    return ($r -match '^\s*[OoYy]')
}
function HashOf([string]$p, [string]$alg) { (Get-FileHash -LiteralPath $p -Algorithm $alg).Hash.ToLower() }
function UrlRel([string]$rel) { ($rel.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/' }
function Mo([int64]$o) { '{0:N1} Mo' -f ($o / 1MB) }
function NewDir([string]$d) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

function Read-Remote([string]$ref, [string]$rel) {
    if ($env:NGR_SOURCE) { return [IO.File]::ReadAllText((Join-Path $env:NGR_SOURCE ($rel -replace '/', '\'))) }
    $wc = New-Object Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'Concorde_NGR_installer')
    try { return $wc.DownloadString("$DEPOT/$ref/" + (UrlRel $rel)) } finally { $wc.Dispose() }
}
function Get-Remote([string]$ref, [string]$rel, [string]$dest) {
    NewDir (Split-Path -Parent $dest)
    if ($env:NGR_SOURCE) { Copy-Item -LiteralPath (Join-Path $env:NGR_SOURCE ($rel -replace '/', '\')) -Destination $dest -Force; return }
    $wc = New-Object Net.WebClient
    $wc.Headers.Add('User-Agent', 'Concorde_NGR_installer')
    try { $wc.DownloadFile("$DEPOT/$ref/" + (UrlRel $rel), $dest) } finally { $wc.Dispose() }
}

# lignes d'un fichier comme les lit le batch (findstr) : LF ou CRLF, octets gardes (Latin-1)
function Read-Lines([string]$p) {
    $t = [IO.File]::ReadAllText($p, $LAT)
    $a = [regex]::Split($t, "\r?\n")
    if ($a.Count -gt 0 -and $a[$a.Count - 1] -eq '') { $a = $a[0..($a.Count - 2)] }
    return ,$a
}
# ecrit en CRLF (comme echo du batch) : meme empreinte MD5 que installer.bat
function Write-Lines([string]$p, $lines) {
    $sb = New-Object Text.StringBuilder
    foreach ($l in $lines) { [void]$sb.Append($l); [void]$sb.Append("`r`n") }
    [IO.File]::WriteAllText($p, $sb.ToString(), $LAT)
}

# ---------------------------------------------------------------- journal d'installation (meme format que installer.bat)
function Read-Etat { if (Test-Path -LiteralPath $script:LOG) { Get-Content -LiteralPath $script:LOG | Where-Object { $_.Trim() -ne '' } } }
function Add-Etat([string]$ligne) {
    $e = @(Read-Etat)
    if ($e -notcontains $ligne) { Add-Content -LiteralPath $script:LOG -Value $ligne -Encoding Ascii }
}
function Set-Version([string]$v) {
    $e = @(Read-Etat | Where-Object { $_ -notlike 'VERSION *' } | Select-Object -Unique)
    $e += "VERSION $v"
    Set-Content -LiteralPath $script:LOG -Value $e -Encoding Ascii
}

# ---------------------------------------------------------------- manifeste
function Parse-Manifest([string]$txt) {
    $res = New-Object System.Collections.ArrayList
    foreach ($ln in [regex]::Split($txt, "\r?\n")) {
        if ($ln -match '^F ([0-9a-fA-F]{64}) (\d+) (.+)$') {
            [void]$res.Add([pscustomobject]@{ Sha = $matches[1].ToLower(); Taille = [int64]$matches[2]; Rel = $matches[3] })
        }
    }
    return ,$res
}
# ou va chaque fichier du depot
function Dest([string]$rel) {
    if ($rel.StartsWith('Concorde_NGR/')) { return @{ Type = 'PLUGIN'; Chemin = (Join-Path $script:PL ($rel -replace '/', '\')); Avion = '' } }
    if ($rel.StartsWith('CONCORDE_FXP/Airfoils/')) { $a = 'airfoils\' + ($rel.Substring(22) -replace '/', '\'); return @{ Type = 'AVION'; Chemin = ($script:AC + $a); Avion = $a } }
    if ($rel.StartsWith('CONCORDE_FXP/objects/')) { $a = 'objects\' + ($rel.Substring(21) -replace '/', '\'); return @{ Type = 'AVION'; Chemin = ($script:AC + $a); Avion = $a } }
    if ($rel -eq 'installer/acf_patch.txt' -or $rel -eq 'installer/ecran_cockpit.txt') { return @{ Type = 'DONNEE'; Chemin = (Join-Path $TMPD ($rel.Substring(10))); Avion = '' } }
    if ($rel -like '*.bat') { return @{ Type = 'RIEN'; Chemin = ''; Avion = '' } }
    return @{ Type = 'DOC'; Chemin = (Join-Path $DOCS ($rel -replace '/', '\')); Avion = '' }
}

# ---------------------------------------------------------------- patch ACF (copie fidele de :patcher de installer.bat)
function Read-Patch([string]$fichier) {
    $P = @{ O = ''; H = ''; MKeys = (New-Object System.Collections.ArrayList); M = @{}; T = (New-Object System.Collections.ArrayList) }
    foreach ($ln in (Read-Lines $fichier)) {
        if ($ln -match '^[ \t]*(\S+)[ \t]+(\S+)(?:[ \t]+(.*))?$') {
            $a = $matches[1]; $b = $matches[2]; $c = [string]$matches[3]
            switch -CaseSensitive ($a) {
                'O' { $P.O = $b.ToLower() }
                'H' { $P.H = $b.ToLower() }
                'M' { [void]$P.MKeys.Add($b); $P.M[$b] = $c }
                'T' { [void]$P.T.Add("$b $c") }
            }
        }
    }
    return $P
}
function Patch-Acf([string]$src, [string]$dst, $P, [bool]$addMiss) {
    $lines = Read-Lines $src
    $N = $null; $hasTab = $false
    foreach ($ln in $lines) {
        if ($ln.StartsWith('P _obja/count ')) { $N = ($ln -split '[ \t]+')[2] }
        if ($ln.Contains('ngb_mcdu_cadre.obj')) { $hasTab = $true }
    }
    $tabdo = ($null -ne $N) -and (-not $hasTab)
    $pfx = '#'; $N1 = 0
    if ($tabdo) { $N1 = [int]$N + 1; $pfx = 'P _obja/' + ([int]$N - 1) + '/' }
    $bloc = @(); foreach ($t in $P.T) { $bloc += "P _obja/$N/$t" }
    $out = New-Object System.Collections.Generic.List[string]
    $inb = $false; $done = $false; $seen = @{}
    foreach ($line0 in $lines) {
        $line = $line0
        if ($tabdo -and -not $done) {
            if ($line.StartsWith($pfx)) { $inb = $true }
            elseif ($inb) { $out.AddRange([string[]]$bloc); $done = $true }
        }
        if ($line.StartsWith('P ')) {
            $k = ($line -split '[ \t]+')[1]
            if ($P.M.ContainsKey($k)) { $line = "P $k " + $P.M[$k]; $seen[$k] = 1 }
            if ($k -ceq '_obja/count' -and $tabdo) {
                if (-not $done) { $out.AddRange([string[]]$bloc); $done = $true }
                $line = "P _obja/count $N1"
            }
        }
        if ($line -ceq 'PROPERTIES_END' -and $addMiss) {
            foreach ($k in $P.MKeys) { if (-not $seen.ContainsKey($k)) { $out.Add("P $k " + $P.M[$k]) } }
        }
        $out.Add($line)
    }
    Write-Lines $dst $out
}

# ---------------------------------------------------------------- ecran MCDU dans le cockpit (copie fidele de :ecran_cockpit)
function Add-Ecran([string]$src, [string]$dst, [string]$ecr) {
    $lines = Read-Lines $src
    $E = @{ V = @(); A = @(); B = @() }
    foreach ($ln in (Read-Lines $ecr)) {
        if ($ln.StartsWith(';')) { continue }
        if ($ln -match '^ *([^ ]+)(?: +(.*))?$') {
            $k = $matches[1]; if ($k -ceq 'V' -or $k -ceq 'A' -or $k -ceq 'B') { $E[$k] += [string]$matches[2] }
        }
    }
    $NV = $null; $NI = $null; $LVT = 0; $LIX = 0; $LAN = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $ln = $lines[$i]
        if ($ln.StartsWith('POINT_COUNTS')) { $t = $ln.Trim() -split '[ \t]+'; $NV = [int]$t[1]; $NI = [int]$t[4] }
        if ($ln.StartsWith('VT')) { $LVT = $i + 1 }
        if ($ln.StartsWith('IDX')) { $LIX = $i + 1 }
        if ($ln.Contains('ANIM_end')) { $LAN = $i + 1 }
    }
    if ($null -eq $NV -or $null -eq $NI -or $LVT -eq 0 -or $LIX -eq 0 -or $LAN -eq 0) { return $false }
    $out = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]; $n = $i + 1
        if ($line.StartsWith('POINT_COUNTS')) { $t = $line.Trim() -split '[ \t]+'; $line = $t[0] + "`t" + ($NV + 4) + "`t" + $t[2] + "`t" + $t[3] + "`t" + ($NI + 6) }
        $out.Add($line)
        if ($n -eq $LVT) { $out.AddRange([string[]]$E.V) }
        if ($n -eq $LIX) { foreach ($x in @($NV, ($NV + 1), ($NV + 2), $NV, ($NV + 2), ($NV + 3))) { $out.Add("IDX`t$x") } }
        if ($n -eq $LAN) { $out.AddRange([string[]]$E.A); $out.Add("`tTRIS`t$NI 6"); $out.AddRange([string[]]$E.B) }
    }
    if ($out.Count -ne $lines.Count + 22) { return $false }
    Write-Lines $dst $out
    return $true
}

# ---------------------------------------------------------------- etape ACF
function Do-Acf([string]$patchFile) {
    $P = Read-Patch $patchFile
    $acf = $script:ACF; $orig = "$acf.originalconcorde"
    if ((HashOf $acf 'MD5') -eq $P.H) { Ok 'ACF deja a jour pour cette version.' 'ACF already up to date for this version.'; return }
    $estNgr = (Select-String -LiteralPath $acf -SimpleMatch 'ngb_mcdu_cadre.obj' -Quiet)
    if (-not $estNgr) {
        # ACF neuf (jamais modifie par NGR, ou nouvelle version de l'avion) : il devient la sauvegarde d'origine
        if (Test-Path -LiteralPath $orig) {
            Move-Item -LiteralPath $orig -Destination "$orig.ancien" -Force
            Msg 'Ancienne sauvegarde renommee .originalconcorde.ancien (ACF non modifie par NGR trouve).' 'Old backup renamed .originalconcorde.ancien (ACF not modified by NGR found).'
        }
        Copy-Item -LiteralPath $acf -Destination $orig -Force
        Msg 'Sauvegarde : CONCORDE_FXP.acf.originalconcorde' 'Backup: CONCORDE_FXP.acf.originalconcorde'
    } elseif (-not (Test-Path -LiteralPath $orig)) {
        Err 'ACF deja modifie par NGR mais sans sauvegarde .originalconcorde : ACF non touche. Voir LISTE_DES_MODIFICATIONS.txt.' 'ACF already modified by NGR but no .originalconcorde backup: ACF not touched. See LIST_OF_CHANGES.txt.'
        return
    }
    $tmp = "$acf.ngr_tmp"
    Msg 'Modification de l''ACF (depuis la sauvegarde d''origine)...' 'Modifying the ACF (from the original backup)...'
    if ((HashOf $orig 'MD5') -eq $P.O) {
        Patch-Acf $orig $tmp $P $false
        if ((HashOf $tmp 'MD5') -ne $P.H) {
            Remove-Item -LiteralPath $tmp -Force
            Err 'ERREUR : resultat inattendu, l''ACF n''a PAS ete modifie.' 'ERROR: unexpected result, the ACF was NOT modified.'
            return
        }
    } else {
        Msg 'Cet ACF n''est pas l''original exact de Colimata (autre version ou deja modifie).' 'This ACF is not the exact Colimata original (other version or already modified).'
        if ((Select-String -LiteralPath $orig -SimpleMatch '!' -Quiet)) { Err 'Caractere ! dans l''ACF : faites-le a la main (LISTE_DES_MODIFICATIONS.txt).' 'Character ! in the ACF: do it by hand (LIST_OF_CHANGES.txt).'; return }
        $txt = [IO.File]::ReadAllText($orig, $LAT)
        $miss = @($P.MKeys | Where-Object { -not $txt.Contains("`nP $_ ") })
        foreach ($k in $miss) { Write-Host "    P $k" }
        $add = $false
        if ($miss.Count -gt 0) {
            Msg "$($miss.Count) ligne(s) attendue(s) absente(s) de cet ACF." "$($miss.Count) expected line(s) missing in this ACF."
            $add = Ask 'Les ajouter a la fin des proprietes ?' 'Add them at the end of the properties?'
        }
        if (-not (Ask 'Forcer les cles une par une dans cet ACF ?' 'Force the keys one by one in this ACF?')) { Msg 'ACF non modifie. Voir LISTE_DES_MODIFICATIONS.txt.' 'ACF not modified. See LIST_OF_CHANGES.txt.'; return }
        Patch-Acf $orig $tmp $P $add
        if ((Get-Item -LiteralPath $tmp).Length -lt 1000) { Remove-Item -LiteralPath $tmp -Force; Err 'ERREUR : fichier produit vide, ACF NON modifie.' 'ERROR: empty output, ACF NOT modified.'; return }
    }
    if ($estNgr) { Copy-Item -LiteralPath $acf -Destination "$acf.ngr_avant_maj" -Force }
    Move-Item -LiteralPath $tmp -Destination $acf -Force
    Ok 'ACF modifie et verifie.' 'ACF modified and verified.'
}

# ---------------------------------------------------------------- etape cockpit
function Do-Cockpit([string]$ecr) {
    $ck = $script:AC + 'CONCORDE_FXP_cockpit.obj'; $orig = "$ck.originalconcorde"
    if (-not (Test-Path -LiteralPath $ck)) { Err 'CONCORDE_FXP_cockpit.obj introuvable : ecran MCDU NON ajoute.' 'CONCORDE_FXP_cockpit.obj not found: MCDU screen NOT added.'; return }
    $estNgr = (Select-String -LiteralPath $ck -SimpleMatch 'ngb/mcdu/panel_enabled' -Quiet)
    if ($estNgr -and -not (Test-Path -LiteralPath $orig)) { Ok 'Ecran MCDU deja dans le cockpit.' 'MCDU screen already in the cockpit.'; return }
    $src = if ($estNgr) { $orig } else { $ck }
    if ((Select-String -LiteralPath $src -SimpleMatch '!' -Quiet)) { Err 'Caractere ! dans le cockpit : ecran MCDU a ajouter a la main.' 'Character ! in the cockpit: add the MCDU screen by hand.'; return }
    $tmp = "$ck.ngr_tmp"
    if (-not (Add-Ecran $src $tmp $ecr)) { Err 'Cockpit de format inconnu : ecran MCDU NON ajoute.' 'Unknown cockpit format: MCDU screen NOT added.'; return }
    if ($estNgr -and (HashOf $tmp 'MD5') -eq (HashOf $ck 'MD5')) { Remove-Item -LiteralPath $tmp -Force; Ok 'Ecran MCDU deja a jour dans le cockpit.' 'MCDU screen already up to date in the cockpit.'; return }
    if (-not $estNgr) {
        if (Test-Path -LiteralPath $orig) { Move-Item -LiteralPath $orig -Destination "$orig.ancien" -Force }
        Copy-Item -LiteralPath $ck -Destination $orig -Force
        Add-Etat 'BAK CONCORDE_FXP_cockpit.obj'
    }
    Move-Item -LiteralPath $tmp -Destination $ck -Force
    Ok 'Ecran MCDU ajoute dans le cockpit (sauvegarde .originalconcorde).' 'MCDU screen added to the cockpit (.originalconcorde backup).'
}

# ---------------------------------------------------------------- installer / mettre a jour
function Do-Install {
    # 1. version
    $stable = ''; $beta = ''
    $canaux = if ($env:NGR_TAG) { "STABLE $env:NGR_TAG" } else { Read-Remote 'main' 'canaux_ngr.txt' }
    foreach ($ln in [regex]::Split($canaux, "\r?\n")) {
        if ($ln -match '^STABLE\s+(\S+)') { $stable = $matches[1] }
        if ($ln -match '^BETA\s+(\S+)') { $beta = $matches[1] }
    }
    if (-not $stable) { Err 'Liste des versions illisible sur GitHub.' 'Version list unreadable on GitHub.'; return }
    $tag = $stable
    if ($beta -and $beta -ne $stable) {
        Msg "  1 = version stable : $stable" "  1 = stable version: $stable"
        Msg "  2 = version beta (essais) : $beta" "  2 = beta version (testing): $beta"
        if ((Read-Host '>') -eq '2') { $tag = $beta }
    }
    Msg "Version choisie : $tag" "Chosen version: $tag"
    # 2. manifeste
    $man = Parse-Manifest (Read-Remote $tag 'manifeste_ngr.txt')
    if ($man.Count -eq 0) { Err 'Manifeste vide ou absent pour cette version.' 'Manifest empty or missing for this version.'; return }
    if (Test-Path -LiteralPath (Join-Path $script:PL 'concorde_mcdu_ngb')) {
        Err 'Ancien plugin concorde_mcdu_ngb present : retirez-le d''abord (conflit sur le port 8087).' 'Old plugin concorde_mcdu_ngb found: remove it first (port 8087 conflict).'; return
    }
    # 3. ce qui a change
    Msg 'Comparaison avec les fichiers installes...' 'Comparing with the installed files...'
    $todo = New-Object System.Collections.ArrayList; $total = [int64]0; $nb = 0
    foreach ($f in $man) {
        $d = Dest $f.Rel
        if ($d.Type -eq 'RIEN') { continue }
        $nb++
        $same = $false
        if (Test-Path -LiteralPath $d.Chemin) {
            if ((Get-Item -LiteralPath $d.Chemin).Length -eq $f.Taille -and (HashOf $d.Chemin 'SHA256') -eq $f.Sha) { $same = $true }
        }
        if (-not $same) { [void]$todo.Add([pscustomobject]@{ F = $f; D = $d }); $total += $f.Taille }
    }
    $oldMan = Join-Path $script:PL 'Concorde_NGR\ngr_manifeste_installe.txt'
    $gone = @()
    if (Test-Path -LiteralPath $oldMan) {
        $neuf = @{}; foreach ($f in $man) { $neuf[$f.Rel] = 1 }
        foreach ($f in (Parse-Manifest ([IO.File]::ReadAllText($oldMan)))) {
            if ($f.Rel.StartsWith('Concorde_NGR/') -and -not $neuf.ContainsKey($f.Rel)) {
                $p = Join-Path $script:PL ($f.Rel -replace '/', '\'); if (Test-Path -LiteralPath $p) { $gone += $p }
            }
        }
    }
    Msg "$($todo.Count) fichier(s) a telecharger ($(Mo $total)), $($gone.Count) a retirer, $($nb - $todo.Count) deja a jour." "$($todo.Count) file(s) to download ($(Mo $total)), $($gone.Count) to remove, $($nb - $todo.Count) already up to date."
    if ($todo.Count -gt 0 -or $gone.Count -gt 0) {
        if (-not (Ask 'Continuer ?' 'Continue?')) { Msg 'Rien n''a ete modifie.' 'Nothing was changed.'; return }
    }
    # 4. telechargements (fichier .ngr_dl verifie avant de remplacer)
    NewDir $TMPD
    $n = 0
    foreach ($x in $todo) {
        $n++; $f = $x.F; $d = $x.D
        Write-Host ("  [{0}/{1}] {2} ({3})" -f $n, $todo.Count, $f.Rel, (Mo $f.Taille))
        $dl = $d.Chemin + '.ngr_dl'; $okDl = $false
        for ($essai = 1; $essai -le 3 -and -not $okDl; $essai++) {
            try { Get-Remote $tag $f.Rel $dl; $okDl = ((HashOf $dl 'SHA256') -eq $f.Sha) } catch { Write-Host "    $($_.Exception.Message)" }
            if (-not $okDl) { Write-Host (T "    essai $essai rate" "    attempt $essai failed") }
        }
        if (-not $okDl) {
            if (Test-Path -LiteralPath $dl) { Remove-Item -LiteralPath $dl -Force }
            Err "ERREUR de telechargement : $($f.Rel). Arret, relancez plus tard (les fichiers deja recus sont gardes)." "Download ERROR: $($f.Rel). Stopped, run again later (files already received are kept)."
            return
        }
        if ($d.Type -eq 'AVION') {
            NewDir $script:AC
            $etat = @(Read-Etat)
            if (Test-Path -LiteralPath $d.Chemin) {
                if (($etat -notcontains "ADD $($d.Avion)") -and ($etat -notcontains "BAK $($d.Avion)")) {
                    if (-not (Test-Path -LiteralPath "$($d.Chemin).originalconcorde")) { Copy-Item -LiteralPath $d.Chemin -Destination "$($d.Chemin).originalconcorde" -Force }
                    Add-Etat "BAK $($d.Avion)"
                }
            } else { if ($etat -notcontains "BAK $($d.Avion)") { Add-Etat "ADD $($d.Avion)" } }
        }
        Move-Item -LiteralPath $dl -Destination $d.Chemin -Force
    }
    foreach ($p in $gone) { Remove-Item -LiteralPath $p -Force; Write-Host "  - $p" }
    # 5. ACF et cockpit (donnees de la version)
    $patch = Join-Path $TMPD 'acf_patch.txt'; $ecr = Join-Path $TMPD 'ecran_cockpit.txt'
    if ((Test-Path -LiteralPath $patch) -and (Test-Path -LiteralPath $ecr)) {
        Do-Acf $patch
        Do-Cockpit $ecr
    } else { Err 'acf_patch.txt / ecran_cockpit.txt absents : ACF non traite.' 'acf_patch.txt / ecran_cockpit.txt missing: ACF not processed.' }
    # 6. memoire de la version installee
    $mtxt = Read-Remote $tag 'manifeste_ngr.txt'
    [IO.File]::WriteAllText($oldMan, $mtxt, [Text.Encoding]::ASCII)
    Add-Etat 'PLUGIN Concorde_NGR'
    Set-Version $tag
    Ok "Concorde NGR $tag installe." "Concorde NGR $tag installed."
    if (Test-Path -LiteralPath $DOCS) { Msg "Notice et listes : $DOCS" "Manual and lists: $DOCS" }
}

# ---------------------------------------------------------------- desinstaller (comme installer.bat)
function Do-Uninstall {
    if (-not (Ask 'Desinstaller : remettre l''ACF d''origine et retirer les fichiers ajoutes ?' 'Uninstall: restore the original ACF and remove the added files?')) { return }
    $acf = $script:ACF
    if (Test-Path -LiteralPath "$acf.originalconcorde") { Move-Item -LiteralPath "$acf.originalconcorde" -Destination $acf -Force; Ok 'ACF d''origine remis.' 'Original ACF restored.' }
    else { Msg 'Pas de sauvegarde .originalconcorde : ACF non touche.' 'No .originalconcorde backup: ACF not touched.' }
    foreach ($ln in (Read-Etat)) {
        if ($ln -match '^ADD (.+)$') { $p = $script:AC + $matches[1]; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
        if ($ln -match '^BAK (.+)$') { $p = $script:AC + $matches[1]; if (Test-Path -LiteralPath "$p.originalconcorde") { Move-Item -LiteralPath "$p.originalconcorde" -Destination $p -Force } }
    }
    if (Test-Path -LiteralPath $script:LOG) { Remove-Item -LiteralPath $script:LOG -Force; Ok 'Fichiers ajoutes retires.' 'Added files removed.' }
    $pl = Join-Path $script:PL 'Concorde_NGR'
    if ((Test-Path -LiteralPath $pl) -and (Ask 'Retirer aussi le plugin Concorde_NGR ?' 'Also remove the Concorde_NGR plugin?')) {
        Remove-Item -LiteralPath $pl -Recurse -Force; Ok 'Plugin retire.' 'Plugin removed.'
    }
}

# ---------------------------------------------------------------- programme principal
try {
    Write-Host ''
    Write-Host ' ===== CONCORDE NGR ====='
    Write-Host ' 1 = Francais     2 = English'
    if ((Read-Host 'Choix / Choice [1]') -eq '2') { $script:L = 'EN' }

    if (-not $env:NGR_XP) {
        if (Get-Process -Name 'X-Plane' -ErrorAction SilentlyContinue) { Err 'X-Plane est ouvert : fermez-le puis relancez.' 'X-Plane is running: close it and run again.'; return }
    }
    # dossier X-Plane 12
    $xps = @()
    if ($env:NGR_XP) { $xps = @($env:NGR_XP) }
    else {
        $f = Join-Path $env:LOCALAPPDATA 'x-plane_install_12.txt'
        if (Test-Path -LiteralPath $f) { foreach ($d in (Get-Content -LiteralPath $f)) { $d = ($d -replace '/', '\').TrimEnd('\'); if ($d -and (Test-Path -LiteralPath "$d\Resources\plugins")) { $xps += $d } } }
    }
    $XP = ''
    if ($xps.Count -eq 1) { $XP = $xps[0] }
    elseif ($xps.Count -gt 1) {
        Msg 'Plusieurs X-Plane 12 :' 'Several X-Plane 12:'
        for ($i = 0; $i -lt $xps.Count; $i++) { Write-Host "  $($i + 1) = $($xps[$i])" }
        $k = [int](Read-Host '>'); if ($k -ge 1 -and $k -le $xps.Count) { $XP = $xps[$k - 1] }
    }
    if (-not $XP) { $XP = (Read-Host (T 'Dossier X-Plane 12 introuvable. Tapez son chemin complet' 'X-Plane 12 folder not found. Type its full path')).Trim('"').TrimEnd('\') }
    if (-not $XP -or -not (Test-Path -LiteralPath "$XP\Resources\plugins")) { Err "Ce dossier n'est pas X-Plane 12 : $XP" "This folder is not X-Plane 12: $XP"; return }
    Msg "X-Plane 12 : $XP" "X-Plane 12: $XP"
    $script:PL = "$XP\Resources\plugins"
    # CONCORDE_FXP.acf
    Msg 'Recherche de CONCORDE_FXP.acf...' 'Looking for CONCORDE_FXP.acf...'
    $acfs = @(Get-ChildItem -LiteralPath "$XP\Aircraft" -Recurse -File -Filter 'CONCORDE_FXP.acf' -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'CONCORDE_FXP.acf' } | ForEach-Object { $_.FullName })
    $ACF = ''
    if ($acfs.Count -eq 1) { $ACF = $acfs[0] }
    elseif ($acfs.Count -gt 1) {
        Msg 'Plusieurs CONCORDE_FXP.acf :' 'Several CONCORDE_FXP.acf:'
        for ($i = 0; $i -lt $acfs.Count; $i++) { Write-Host "  $($i + 1) = $($acfs[$i])" }
        $k = [int](Read-Host '>'); if ($k -ge 1 -and $k -le $acfs.Count) { $ACF = $acfs[$k - 1] }
    }
    if (-not $ACF) { $ACF = (Read-Host (T 'CONCORDE_FXP.acf introuvable. Tapez le chemin complet du fichier .acf' 'CONCORDE_FXP.acf not found. Type the full path of the .acf file')).Trim('"') }
    if (-not $ACF -or -not (Test-Path -LiteralPath $ACF)) { Err 'Fichier introuvable.' 'File not found.'; return }
    $script:ACF = $ACF
    $script:AC = (Split-Path -Parent $ACF) + '\'
    $script:LOG = $script:AC + 'ngr_installe.txt'
    Msg "Avion : $ACF" "Aircraft: $ACF"
    $vi = (Read-Etat | Where-Object { $_ -like 'VERSION *' } | Select-Object -Last 1)
    if ($vi) { Msg "Version installee : $($vi.Substring(8))" "Installed version: $($vi.Substring(8))" }
    elseif (Test-Path -LiteralPath $script:LOG) { Msg 'Version installee : ancienne (installer.bat ou Skunkcrafts)' 'Installed version: old (installer.bat or Skunkcrafts)' }

    while ($true) {
        Write-Host ''
        Msg '  1 = Installer ou mettre a jour (seulement les fichiers changes)' '  1 = Install or update (changed files only)'
        Msg '  2 = Desinstaller' '  2 = Uninstall'
        Msg '  3 = Quitter' '  3 = Quit'
        $m = Read-Host '>'
        if ($m -eq '1') { Do-Install; break }
        if ($m -eq '2') { Do-Uninstall; break }
        if ($m -eq '3') { break }
    }
} catch {
    Err "ERREUR : $($_.Exception.Message)" "ERROR: $($_.Exception.Message)"
    Err 'Rien d''autre n''a ete modifie apres cette erreur. Copiez ce message sur le Discord.' 'Nothing else was changed after this error. Copy this message to the Discord.'
}
