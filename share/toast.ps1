param(
    # Chemin d'un fichier UTF-8 de 3 lignes : titre, corps, attribution.
    #
    # Le texte ne transite PAS par les arguments : PowerShell 5.1 lit les .ps1 et
    # ses arguments en ANSI, ce qui transforme « Permission demandée » en
    # « Permission demand?e ». On lit donc un fichier en forçant l'UTF-8.
    [Parameter(Mandatory = $true)][string]$ContentFile,
    # scenario="reminder" : le toast reste affiché jusqu'à interaction.
    [switch]$Persist
)

[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType=WindowsRuntime] > $null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType=WindowsRuntime] > $null

# Un toast doit être émis au nom d'une application déjà connue de Windows.
# On emprunte l'AppUserModelID de PowerShell, enregistré d'office.
$AppId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'

$lines = [System.IO.File]::ReadAllLines($ContentFile, [System.Text.Encoding]::UTF8)
$Title       = if ($lines.Count -gt 0) { $lines[0] } else { 'Claude Code' }
$Message     = if ($lines.Count -gt 1) { $lines[1] } else { '' }
$Attribution = if ($lines.Count -gt 2) { $lines[2] } else { '' }

function Esc([string]$s) { [System.Security.SecurityElement]::Escape($s) }

# Le template ToastGeneric accepte jusqu'à 3 <text>. Les blocs <group>/<subgroup>
# (colonnes) sont acceptés par le parseur mais ne s'affichent pas : ne pas s'en servir.
$attrLine = if ($Attribution) {
    '<text placement="attribution">' + (Esc $Attribution) + '</text>'
} else { '' }

$scenario = if ($Persist) { ' scenario="reminder"' } else { '' }

# audio silent : le son est joué séparément (SoundPlayer), à volume maîtrisé.
$xml = @"
<toast activationType="protocol"$scenario>
  <visual>
    <binding template="ToastGeneric">
      <text>$(Esc $Title)</text>
      <text>$(Esc $Message)</text>
      $attrLine
    </binding>
  </visual>
  <audio silent="true"/>
</toast>
"@

$doc = New-Object Windows.Data.Xml.Dom.XmlDocument
$doc.LoadXml($xml)
$toast = New-Object Windows.UI.Notifications.ToastNotification $doc
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show($toast)
