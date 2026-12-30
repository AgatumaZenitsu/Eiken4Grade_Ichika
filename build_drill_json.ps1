# ① 画像フォルダとJSONのパス
$ImageDir   = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_images"
$OutputJson = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_data.json"

# ② 実行時に Gemini APIキーを入力
$ApiKey = Read-Host "Gemini APIキー（AIza...）を貼り付けて Enter を押してください"
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    Write-Host "APIキーが空のため終了します。" -ForegroundColor Red
    exit
}

$Endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=$ApiKey"

# 既存の drill_data.json を読み込み（成功済みのページを保持）
$AllLessons = @()
$ExistingIds = @{}
if (Test-Path $OutputJson) {
    $rawExisting = [System.IO.File]::ReadAllText($OutputJson, [System.Text.Encoding]::UTF8)
    if (![string]::IsNullOrWhiteSpace($rawExisting)) {
        $loaded = $rawExisting | ConvertFrom-Json
        foreach ($item in @($loaded)) {
            $AllLessons += $item
            $ExistingIds[$item.id] = $true
        }
    }
}

Write-Host "すでに登録済み: $($AllLessons.Count) ページ（これらはスキップします）`n" -ForegroundColor Cyan

$Images = Get-ChildItem -Path $ImageDir -File |
    Where-Object { $_.Extension -match '^\.(jpg|jpeg|png)$' } |
    Sort-Object { [regex]::Replace($_.Name, '\d+', { $args[0].Value.PadLeft(6, '0') }) }

$added = 0
$skip = 0

foreach ($img in $Images) {
    $baseId = [System.IO.Path]::GetFileNameWithoutExtension($img.Name)

    # すでに登録済みならスキップ
    if ($ExistingIds.ContainsKey($baseId)) {
        continue
    }

    Write-Host "再解析中: $($img.Name) ..." -NoNewline

    $bytes  = [System.IO.File]::ReadAllBytes($img.FullName)
    $base64 = [System.Convert]::ToBase64String($bytes)
    $mime   = if ($img.Extension -ieq ".png") { "image/png" } else { "image/jpeg" }

    $prompt = @"
この画像は小学3年生向けの英検4級ドリルのページ写真です。
画像が横向き・逆さまの場合も頭の中で正しい向きに回転させて内容を読み取ってください。

以下のルールに従い、JSONオブジェクトのみを出力してください。
1. ページ内に選択式の問題（1〜4番、1〜3番、または2択のおまけ問題など）がある場合は、すべての問題を questions 配列に抽出してください。
2. 解説・答えのみのページや、会話表現のまとめのみで選択問題がないページは、questions を空配列 [] にしてください。
3. answer は必ず 1〜4 の整数にしてください（2択の場合は 1 または 2）。
4. audio は正解を入れた完成形の英語文（音声読み上げ用）にしてください。
5. translation と tip は小学3年生が読めるようひらがな多めにし、難しい文法用語は使わないでください。
6. defaultRotate は、画像を正しい向きで表示するために時計回りに何度回転させるべきか（0, 90, 180, 270 のいずれか）を判定してください。

【出力JSON形式】
{
  "title": "P.62〜63 LESSON 12 まとまった英文の内容を聞き取る",
  "defaultRotate": 90,
  "questions": [
    {
      "id": "${baseId}_q1",
      "label": "やってみよう！2",
      "audio": "Some tennis balls and a towel.",
      "answer": 4,
      "choicesText": ["1: ...", "2: ...", "3: ...", "4: ..."],
      "translation": "テニスボールと タオル。",
      "tip": "ポイントの かいせつ"
    }
  ]
}
"@

    $body = @{
        contents = @(
            @{
                parts = @(
                    @{ text = $prompt }
                    @{
                        inline_data = @{
                            mime_type = $mime
                            data      = $base64
                        }
                    }
                )
            }
        )
        generationConfig = @{
            responseMimeType = "application/json"
            temperature      = 0.2
        }
    } | ConvertTo-Json -Depth 10

    # 503エラー対策：最大3回まで自動リトライ
    $success = $false
    for ($try = 1; $try -le 3; $try++) {
        try {
            $response = Invoke-RestMethod -Uri $Endpoint -Method Post -ContentType "application/json; charset=utf-8" -Body $body
            $jsonText = $response.candidates[0].content.parts[0].text
            $parsed   = $jsonText | ConvertFrom-Json

            if ($parsed.questions -and $parsed.questions.Count -gt 0) {
                $AllLessons += [PSCustomObject]@{
                    id            = $baseId
                    title         = $parsed.title
                    image         = "./drill_images/$($img.Name)"
                    defaultRotate = [int]$parsed.defaultRotate
                    questions     = $parsed.questions
                }
                Write-Host " -> $($parsed.questions.Count) 問を追加 [OK]" -ForegroundColor Green
                $added++
            }
            else {
                Write-Host " -> 問題なし（解説/まとめページ）" -ForegroundColor Yellow
                $skip++
            }
            $success = $true
            break
        }
        catch {
            if ($try -lt 3) {
                Write-Host " (503混雑のため5秒待って再試行 $try/3...)" -NoNewline -ForegroundColor DarkYellow
                Start-Sleep -Seconds 5
            } else {
                Write-Host " [失敗: $($_.Exception.Message)]" -ForegroundColor Red
                $skip++
            }
        }
    }

    Start-Sleep -Seconds 2
}

# ページ番号順に並び替えて保存
$SortedLessons = $AllLessons | Sort-Object { [regex]::Replace($_.id, '\d+', { $args[0].Value.PadLeft(6, '0') }) }
$finalJson = ConvertTo-Json -InputObject @($SortedLessons) -Depth 10
[System.IO.File]::WriteAllText($OutputJson, $finalJson, (New-Object System.Text.UTF8Encoding $false))

Write-Host "`n完了！ 新しく $added ページ追加しました（合計: $($SortedLessons.Count) ページ）。" -ForegroundColor Cyan