import fs from 'node:fs';
import path from 'node:path';

const API_KEY = process.env.GEMINI_API_KEY;
if (!API_KEY) {
  console.error('❌ GEMINI_API_KEY が設定されていません。');
  process.exit(1);
}

const ROOT = process.cwd();
const SYLLABUS_PATH = path.join(ROOT, 'syllabus.txt');
const HISTORY_PATH = path.join(ROOT, 'question_history.json');
const OUTPUT_PATH = path.join(ROOT, 'daily_questions.json');

const START_DATE_JST = '2026-12-29'; // Day 1

// 1日に生成する各ゲームの問題数
const TARGET_COUNTS = {
  listen: 6,   // 👂 さいしょの1ご キャッチ（3択）
  magic: 6,    // 🧩 まほうルール 2たくクイズ（2択）
  treasure: 3  // 🗺️ 3ステップ たからさがし（3択）
};

// 日本時間（JST）の YYYY-MM-DD を取得
function getJstDateStr(date = new Date()) {
  const jst = new Date(date.getTime() + 9 * 60 * 60 * 1000);
  return jst.toISOString().slice(0, 10);
}

// 開始日からの経過日数（Day 1〜27）を計算
function getMissionDay(todayStr) {
  const start = new Date(`${START_DATE_JST}T00:00:00Z`);
  const today = new Date(`${todayStr}T00:00:00Z`);
  const diffDays = Math.floor((today - start) / (1000 * 60 * 60 * 24)) + 1;
  return Math.max(1, Math.min(27, diffDays));
}

// 重複判定用フィンガープリント
function fingerprint(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/[^a-z0-9]/g, '')
    .slice(0, 120);
}

async function callGemini(prompt, { maxRetries = 4 } = {}) {
  const apiKey = process.env.GEMINI_API_KEY;
  if (!apiKey) {
    throw new Error('GEMINI_API_KEY が設定されていません');
  }

  // 必要に応じて現在ご利用中のモデル名に合わせて変更してください
  const model = 'gemini-3.5-flash';
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;

  for (let attempt = 1; attempt <= maxRetries; attempt++) {
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }] }],
        generationConfig: {
          responseMimeType: 'application/json',
          temperature: 0.9
        }
      })
    });

    if (res.ok) {
      const data = await res.json();
      const text = data?.candidates?.[0]?.content?.parts?.[0]?.text;
      if (!text) {
        throw new Error('Gemini API の応答が空でした');
      }
      return text;
    }

    const errText = await res.text();
    const isRetryable = res.status === 503 || res.status === 429 || res.status === 500;

    if (isRetryable && attempt < maxRetries) {
      // 3秒 → 6秒 → 12秒 と待機時間を延ばして再試行
      const waitMs = 3000 * Math.pow(2, attempt - 1);
      console.warn(
        `⚠️ Gemini API Error (${res.status}). ${waitMs / 1000}秒後にリトライします (${attempt}/${maxRetries})...`
      );
      await new Promise((r) => setTimeout(r, waitMs));
      continue;
    }

    throw new Error(`Gemini API Error (${res.status}): ${errText}`);
  }
}

function isValidChoiceItem(item, expectedChoiceLen) {
  return (
    item &&
    Array.isArray(item.choices) &&
    item.choices.length === expectedChoiceLen &&
    Number.isInteger(item.correct) &&
    item.correct >= 0 &&
    item.correct < expectedChoiceLen &&
    typeof item.tip === 'string' &&
    item.tip.trim().length > 0
  );
}

async function main() {
  const today = getJstDateStr();
  const dayNumber = getMissionDay(today);

  if (!fs.existsSync(SYLLABUS_PATH)) {
    throw new Error('syllabus.txt が見つかりません。リポジトリ直下に配置してください。');
  }

  const syllabus = fs.readFileSync(SYLLABUS_PATH, 'utf-8');
  const history = fs.existsSync(HISTORY_PATH)
    ? JSON.parse(fs.readFileSync(HISTORY_PATH, 'utf-8'))
    : [];

  const existingFingerprints = new Set(history.map((item) => fingerprint(item.keyText)));
  const recentBannedList = history.slice(-200).map((item) => `- ${item.keyText}`).join('\n');

  const prompt = `
あなたは小学3年生（いちか）専属の英検4級カリスマ講師です。
以下の【シラバス（Knowledge）】に基づき、${today}（Day ${dayNumber} / 全27日）のための完全新作問題を3種類のミニゲーム形式で作ってください。

【シラバス（Knowledge）】
${syllabus}

【必須ルール】
1. 文法用語（不定詞、助動詞、過去形、三人称単数、前置詞など）は禁止。
   代わりに「きのうタイムマシン」「〜したいへんしん」「だれが＋どうする がったいパズル」「へんじキャッチボール」「たからさがし」など、小3が直感でわかる言葉を使うこと。
2. 日本語は小学3年生がひとりで読めるよう、ひらがな多め（わかち書きぎみ）にすること。
3. 以下の【過去に出題済みの英文リスト】と同一・酷似する英文は絶対に使わないこと。登場人物の名前・場所・食べ物・行動を毎回新しく変えること。
4. 英語の文の中にHTMLタグは入れないこと（magic の prompt の改行のみ <br> を使用可）。

【過去に出題済みの英文リスト（出題禁止）】
${recentBannedList || '（まだありません）'}

【出力するJSONの厳密なスキーマ】
{
  "theme": "Day ${dayNumber}の楽しい一言テーマ（例：きのうタイムマシン＆さいしょの1ご キャッチ！）",
  "listen": [
    // ちょうど ${TARGET_COUNTS.listen} 問。3択（choices は必ず3つ、correct は 0〜2）
    {
      "id": "${today}-l1",
      "audio": "Where did you buy that cap?",
      "firstWord": "Where（どこ）",
      "prompt": "さいしょの 1ご を キャッチ！なにを きいてるかな？",
      "choices": [
        "その ぼうしは どこで かったの？",
        "その ぼうしは いつ かったの？",
        "その ぼうしは だれの もの？"
      ],
      "correct": 0,
      "tip": "「Where（ウェア）＝ どこ！」さいしょに ウェア が きこえたら、ばしょを きいてるよ！"
    }
  ],
  "magic": [
    // ちょうど ${TARGET_COUNTS.magic} 問。2択（choices は必ず2つ、correct は 0〜1）
    {
      "id": "${today}-m1",
      "tag": "⏰ きのうタイムマシン",
      "audio": "My brother made curry yesterday.",
      "prompt": "きのう おにいちゃんが カレーを「つくった」よ！<br>My brother (  ) curry yesterday.",
      "choices": ["make", "made"],
      "correct": 1,
      "tip": "「きのう（yesterday）」が あったら きのうタイムマシン！make は made（つくった）に へんしん！"
    }
  ],
  "treasure": [
    // ちょうど ${TARGET_COUNTS.treasure} 問。3択（choices は必ず3つ、correct は 0〜2）
    // passage は3〜4文のやさしい英語。highlightWords は passage 内にそのまま出現する1〜3語の配列。
    {
      "id": "${today}-t1",
      "question": "What day does Riku play basketball?（リクが バスケを するのは なんようび？）",
      "keyword": "basketball / Friday",
      "passage": "Riku is in the fourth grade. He loves sports very much. He plays basketball with his friends on Friday. After practice, they drink cold water.",
      "highlightWords": ["basketball", "Friday"],
      "choices": [
        "On Tuesday（かようび）",
        "On Friday（きんようび）",
        "On Sunday（にちようび）"
      ],
      "correct": 1,
      "tip": "ぜんぶ よまなくて OK！「basketball」を たからさがし したら、おなじ ぶんに「on Friday」が あったね！"
    }
  ]
}
`;

  console.log(`🎯 Generating Day ${dayNumber} (${today}) 3-game questions...`);
  const rawText = await callGemini(prompt);
  let generated;
  try {
    generated = JSON.parse(rawText.replace(/^\s*```(?:json)?\s*|\s*```\s*$/g, ''));
  } catch (e) {
    throw new Error(`Gemini の応答を JSON として解析できませんでした: ${e.message}\n${rawText.slice(0, 500)}`);
  }
  if (Array.isArray(generated)) generated = generated[0] || {};

  const acceptedListen = [];
  for (const q of Array.isArray(generated.listen) ? generated.listen : []) {
    if (!isValidChoiceItem(q, 3) || !q.audio || !q.prompt) continue;
    const fp = fingerprint(q.audio);
    if (!fp || existingFingerprints.has(fp)) {
      console.log(`⚠️ listen 重複スキップ: ${q.audio}`);
      continue;
    }
    existingFingerprints.add(fp);
    acceptedListen.push({
      id: `${today}-l${acceptedListen.length + 1}`,
      audio: String(q.audio).trim(),
      firstWord: String(q.firstWord || '').trim(),
      prompt: String(q.prompt).trim(),
      choices: q.choices.map((c) => String(c).trim()),
      correct: q.correct,
      tip: String(q.tip).trim()
    });
    history.push({ date: today, day: dayNumber, type: 'listen', keyText: q.audio });
  }

  const acceptedMagic = [];
  for (const q of Array.isArray(generated.magic) ? generated.magic : []) {
    if (!isValidChoiceItem(q, 2) || !q.audio || !q.prompt) continue;
    const fp = fingerprint(q.audio);
    if (!fp || existingFingerprints.has(fp)) {
      console.log(`⚠️ magic 重複スキップ: ${q.audio}`);
      continue;
    }
    existingFingerprints.add(fp);
    acceptedMagic.push({
      id: `${today}-m${acceptedMagic.length + 1}`,
      tag: String(q.tag || '✨ まほうルール').trim(),
      audio: String(q.audio).trim(),
      prompt: String(q.prompt).trim(),
      choices: q.choices.map((c) => String(c).trim()),
      correct: q.correct,
      tip: String(q.tip).trim()
    });
    history.push({ date: today, day: dayNumber, type: 'magic', keyText: q.audio });
  }

  const acceptedTreasure = [];
  for (const q of Array.isArray(generated.treasure) ? generated.treasure : []) {
    if (!isValidChoiceItem(q, 3) || !q.question || !q.passage) continue;
    const fp = fingerprint(q.passage);
    if (!fp || existingFingerprints.has(fp)) {
      console.log(`⚠️ treasure 重複スキップ: ${q.question}`);
      continue;
    }
    existingFingerprints.add(fp);
    acceptedTreasure.push({
      id: `${today}-t${acceptedTreasure.length + 1}`,
      question: String(q.question).trim(),
      keyword: String(q.keyword || '').trim(),
      passage: String(q.passage).trim(),
      highlightWords: Array.isArray(q.highlightWords)
        ? q.highlightWords.map((w) => String(w).trim()).filter(Boolean)
        : [],
      choices: q.choices.map((c) => String(c).trim()),
      correct: q.correct,
      tip: String(q.tip).trim()
    });
    history.push({ date: today, day: dayNumber, type: 'treasure', keyText: q.passage });
  }

  if (acceptedListen.length === 0 && acceptedMagic.length === 0 && acceptedTreasure.length === 0) {
    throw new Error('有効な新規問題が1問も生成されませんでした。');
  }

  const outputPayload = {
    date: today,
    day: dayNumber,
    theme: generated.theme || `Day ${dayNumber} きょうのスペシャルチャレンジ`,
    generatedAt: new Date().toISOString(),
    listen: acceptedListen,
    magic: acceptedMagic,
    treasure: acceptedTreasure
  };

  fs.writeFileSync(OUTPUT_PATH, JSON.stringify(outputPayload, null, 2) + '\n', 'utf-8');
  fs.writeFileSync(HISTORY_PATH, JSON.stringify(history, null, 2) + '\n', 'utf-8');

  console.log(
    `✅ 完了！ listen:${acceptedListen.length} / magic:${acceptedMagic.length} / treasure:${acceptedTreasure.length} を保存しました（累計履歴: ${history.length}問）。`
  );
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});