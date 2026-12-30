# ① 画像フォルダと出力先JSONのパス
$ImageDir = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_images"
$OutputJson = "D:\アプリ諸々\Eiken4Grade_Ichika\drill_data.json"

# ② 実行時に Gemini APIキーを入力
$ApiKey = Read-Host "Gemini APIキー（AIza...）を貼り付けて Enter を押してください"
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    Write-Host "APIキーが空のため終了します。" -ForegroundColor Red
    exit
}

$Endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=$ApiKey"

# 画像をページ番号順（自然順）に取得
$Images = Get-ChildItem -Path $ImageDir -File |
Where-Object { $_.Extension -match '^\.(jpg|jpeg|png)$' } |
Sort-Object { [regex]::Replace($_.Name, '\d+', { $args[0].Value.PadLeft(6, '0') }) }

Write-Host "対象画像: $($Images.Count) 枚の解析を開始します...`n" -ForegroundColor Cyan

$AllLessons = @()
$ok = 0
$skip = 0

foreach ($img in $Images) {
    Write-Host "解析中: $($img.Name) ..." -NoNewline

    try {
        $bytes = [System.IO.File]::ReadAllBytes($img.FullName)
        $base64 = [System.Convert]::ToBase64String($bytes)
        $mime = if ($img.Extension -ieq ".png") { "image/png" } else { "image/jpeg" }
        $baseId = [System.IO.Path]::GetFileNameWithoutExtension($img.Name)

        $prompt = @"
この画像は小学3年生向けの英検4級ドリルのページ写真です。
画像が横向き・逆さまの場合も頭の中で正しい向きに回転させて内容を読み取ってください。

以下のルールに従い、JSONオブジェクトのみを出力してください。

【ルール】
1. ページ内に選択式の問題（1〜4番、1〜3番、または2択のおまけ問題など）がある場合は、すべての問題を questions 配列に抽出してください。
2. 解説・答えのみのページや、会話表現のまとめのみで選択問題がないページは、questions を空配列 [] にしてください。
3. answer は必ず 1〜4 の整数にしてください（2択の場合は 1 または 2）。
4. audio は正解を入れた完成形の英語文（音声読み上げ用）にしてください。
5. translation と tip は小学3年生が読めるようひらがな多めにし、難しい文法用語（不定詞・助動詞・過去進行形など）は使わないでください。
6. defaultRotate は、画像を正しい向きで表示するために時計回りに何度回転させるべきか（0, 90, 180, 270 のいずれか）を判定してください。

【出力JSON形式】
{
  "title": "P.18〜19 LESSON 1 〜だった",
  "defaultRotate": 270,
  "questions": [
    {
      "id": "${baseId}_q1",
      "label": "やってみよう！1【準備運動】",
      "audio": "I was at Ken's house yesterday.",
      "answer": 3,
      "choicesText": ["1: am", "2: were", "3: was", "4: is"],
      "translation": "わたしは きのう、ケンの いえに いました。",
      "tip": "「きのう（yesterday）」のおはなしだから きのうタイムマシン！『I』のときは『was』をえらぶよ！"
    }
  ]
}
"@

        $body = @{
            contents         = @(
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

        $response = Invoke-RestMethod -Uri $Endpoint -Method Post -ContentType "application/json; charset=utf-8" -Body $body
        $jsonText = $response.candidates[0].content.parts[0].text
        $parsed = $jsonText | ConvertFrom-Json

        if ($parsed.questions -and $parsed.questions.Count -gt 0) {
            $AllLessons += [PSCustomObject]@{
                id            = $baseId
                title         = $parsed.title
                image         = "./drill_images/$($img.Name)"
                defaultRotate = [int]$parsed.defaultRotate
                questions     = $parsed.questions
            }
            Write-Host " -> $($parsed.questions.Count) 問を抽出 [OK]" -ForegroundColor Green
            $ok++
        }
        else {
            Write-Host " -> 問題なし（解説/まとめページのためスキップ）" -ForegroundColor Yellow
            $skip++
        }

        # 無料枠のレート制限を避けるため2秒待機
        Start-Sleep -Seconds 2
    }
    catch {
        Write-Host " [エラー: $($_.Exception.Message)]" -ForegroundColor Red
        $skip++
    }
}

# UTF-8（BOMなし）で drill_data.json に保存
$finalJson = ConvertTo-Json -InputObject @($AllLessons) -Depth 10
[System.IO.File]::WriteAllText($OutputJson, $finalJson, (New-Object System.Text.UTF8Encoding $false))

Write-Host "`n完了！ $ok ページ分のデータを drill_data.json に保存しました（スキップ: $skip 枚）。" -ForegroundColor Cyan