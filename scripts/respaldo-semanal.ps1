# Respaldo semanal cifrado de la base. Lo lanza el Programador de tareas de
# Windows (docs/recuperacion.md, sección 7.3). También se puede correr a mano:
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\respaldo-semanal.ps1 -Origen dev
#
# La frase NO va en el comando ni en la tarea: se lee de un archivo protegido
# con DPAPI (Export-Clixml de un SecureString), que solo puede descifrar el
# mismo usuario de Windows en el mismo equipo. Se pasa a node solo por la
# variable RESPALDO_CLAVE de ESTE proceso y se borra al terminar.
# Deja una línea por corrida en backups\respaldo-semanal.log (solo conteos).

param(
  [ValidateSet('dev', 'prod')] [string]$Origen = 'prod',
  [string]$ArchivoClave = (Join-Path $env:LOCALAPPDATA 'AntroApp\respaldo-clave.xml'),
  [ValidateRange(1, 520)] [int]$RetenerSemanas = 8
)

$raiz = Split-Path -Parent $PSScriptRoot
$dirBackups = Join-Path $raiz 'backups'
$log = Join-Path $dirBackups 'respaldo-semanal.log'
New-Item -ItemType Directory -Force $dirBackups | Out-Null

function Add-Bitacora([string]$texto) {
  $linea = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Origen, $texto
  Add-Content -Path $log -Value $linea -Encoding utf8
}

$codigo = 1
$salidaTmp = Join-Path $env:TEMP ("antroapp-respaldo-{0}.out" -f $PID)
$errorTmp = Join-Path $env:TEMP ("antroapp-respaldo-{0}.err" -f $PID)
try {
  if (-not (Test-Path $ArchivoClave)) { throw "No existe el archivo de la frase ($ArchivoClave). Ver docs/recuperacion.md, 7.3." }
  $node = (Get-Command node -ErrorAction Stop).Source
  $segura = Import-Clixml -Path $ArchivoClave
  $env:RESPALDO_CLAVE = [System.Net.NetworkCredential]::new('', $segura).Password
  $argumentos = @('scripts\respaldar-base.mjs', "--retener=$RetenerSemanas")
  if ($Origen -eq 'prod') { $argumentos += '--produccion' }
  $proc = Start-Process -FilePath $node -ArgumentList $argumentos -WorkingDirectory $raiz -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $salidaTmp -RedirectStandardError $errorTmp
  $codigo = $proc.ExitCode
  $texto = ((Get-Content $salidaTmp -Raw -Encoding utf8) + (Get-Content $errorTmp -Raw -Encoding utf8)) -replace '\s+', ' '
  if ($codigo -eq 0) { Add-Bitacora "OK $texto" } else { Add-Bitacora "FALLA (código $codigo) $texto" }
}
catch {
  Add-Bitacora "FALLA $($_.Exception.Message)"
}
finally {
  Remove-Item Env:RESPALDO_CLAVE -ErrorAction SilentlyContinue
  Remove-Item $salidaTmp, $errorTmp -ErrorAction SilentlyContinue
}
exit $codigo
