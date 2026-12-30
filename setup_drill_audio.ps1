$AudioDir = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_audio"
$JsonPath = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_data.json"

# 1. drill_data.json を読み込み（配列として正しく展開）
$rawJson = [System.IO.File]::ReadAllText($JsonPath, [System.Text.Encoding]::UTF8)
$lessons = $rawJson | ConvertFrom-Json
if ($lessons -isnot [System.Array]) {
    $lessons = @($lessons)
}

if ($lessons.Count -eq 0) {
    Write-Host "エラー: drill_data.json が空のため中止しました。" -ForegroundColor Red
    exit 1
}

# 2. drill_audio フォルダの MP3 を取得
$allAudio = @(Get-ChildItem -Path $AudioDir -Filter "*.mp3" |
    Sort-Object { [regex]::Replace($_.Name, '\d+', { $args[0].Value.PadLeft(6, '0') }) })

Write-Host "対象レッスン: $($lessons.Count) ページ / 音声ファイル: $($allAudio.Count) 個" -ForegroundColor Cyan

$linkedPages = 0

foreach ($lesson in $lessons) {
    $matched = @()

    if ($lesson.title -match '(?i)LESSON\s*(\d+)') {
        $num = $Matches[1]
        $files = @($allAudio | Where-Object { $_.Name -match "(?i)lesson${num}_" })

        foreach ($af in $files) {
            $trackNo = if ($af.Name -match '^(\d+)_') { "トラック$($Matches[1])" } else { "音声" }
            $kind = if ($af.Name -match 'rei') { "れいぶん" }
                    elseif ($af.Name -match 'yattemiyo') { "やってみよう！" }
                    elseif ($af.Name -match 'kiitemiyou') { "きいてみよう！" }
                    else { "おんせい" }

            $matched += [PSCustomObject]@{
                label = "🔊 $trackNo（$kind）"
                file  = "./drill_audio/$($af.Name)"
            }
        }
    }

    if ($matched.Count -gt 0) { $linkedPages++ }

    if ($lesson.PSObject.Properties['audioFiles']) {
        $lesson.audioFiles = $matched
    } else {
        $lesson | Add-Member -NotePropertyName "audioFiles" -NotePropertyValue $matched
    }
}

# 3. UTF-8（BOMなし）で保存
$outJson = ConvertTo-Json -InputObject $lessons -Depth 10
[System.IO.File]::WriteAllText($JsonPath, $outJson, (New-Object System.Text.UTF8Encoding $false))

Write-Host "完了！ $linkedPages / $($lessons.Count) ページにMP3音声を紐づけました！" -ForegroundColor Green