#!/bin/bash
# DeepSeek 延迟自测：./diagnose_deepseek.sh sk-你的key
# 依次测：小请求(flash) → 模拟小票解析(flash) → 模拟小票解析(pro)
set -u

KEY="${1:-${DEEPSEEK_API_KEY:-}}"
if [ -z "$KEY" ]; then
  echo "用法: ./diagnose_deepseek.sh sk-你的key"
  exit 1
fi

ENDPOINT="https://api.deepseek.com/chat/completions"

RECEIPT_LINES='Costco Wholesale Monterey Park #1318\nE 931484 KS WATER GAL 5.49\nE 9900000000 CA REDEMP VA 0.60\nE 931484 KS WATER GAL 5.49\nE 9900000000 CA REDEMP VA 0.60\nE 521456 KS D-GRN TEA 10.79\nE 6600000000 CA REDEMP VA 1.75\nE 782796 ***KSWTR40PK 3.99\nE 6900000000 CA REDEMP VA 2.00\nE 1394201 KS COCO WATE 10.99\nE 1394201 KS COCO WATE 10.99\nE 31255 CAULIFLOWER 7.49\nE 1068083 ORG FR EGGS 7.49\nE 34182 CHUCK STEAK 39.22\nE 0000378935 / BEEF CHUCK 8.00-\nE 939542 ORGFRNCHBEAN 8.49\nE 57554 BLUEBERRIES 7.89\nE 57554 BLUEBERRIES 7.89\nE 126718 SHALLOTS 4.99\nE 1036732 ORG CELERY 6.49\nE 39036 ROMAINE 3.89\nE 2619 ORG BANANAS 2.19\nSUBTOTAL 152.90\nTAX 0.00\n**** TOTAL 152.90'

run_test() {
  local label="$1" model="$2" max_tokens="$3" user_content="$4" response_format="$5"
  local body
  body=$(cat <<EOF
{
  "model": "$model",
  "temperature": 0,
  "max_tokens": $max_tokens,
  "thinking": {"type": "disabled"},
  $response_format
  "messages": [
    {"role": "system", "content": "You convert receipt OCR text into structured receipt JSON with items, taxMinor, tipMinor, discountMinor, totalMinor in integer minor units."},
    {"role": "user", "content": "$user_content"}
  ]
}
EOF
)
  echo "── $label ($model) ──"
  local out
  out=$(curl -sS -o /tmp/ds_diag_resp.json -w "%{http_code} %{time_total}" \
    --max-time 120 -X POST "$ENDPOINT" \
    -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
    -d "$body" 2>&1)
  local code="${out%% *}" total="${out##* }"
  echo "HTTP $code, 耗时 ${total}s"
  if [ "$code" = "200" ]; then
    python3 -c "
import json
d = json.load(open('/tmp/ds_diag_resp.json'))
u = d.get('usage', {})
print(f\"  输入 {u.get('prompt_tokens','?')} tokens, 输出 {u.get('completion_tokens','?')} tokens\")
print('  内容开头:', d['choices'][0]['message']['content'][:80].replace(chr(10),' '))
" 2>/dev/null || true
  else
    head -c 300 /tmp/ds_diag_resp.json; echo
  fi
  echo
}

echo "0) 无鉴权连通性"
curl -sS -o /dev/null -w "HTTP %{http_code}, 耗时 %{time_total}s\n\n" -X POST "$ENDPOINT" \
  -H "Content-Type: application/json" -d '{}' --max-time 15

run_test "1) 小请求基准" "deepseek-v4-flash" 16 "Reply with the word ok in json: {\\\"ok\\\": true}" '"response_format": {"type": "json_object"},'
run_test "2) 模拟小票解析" "deepseek-v4-flash" 8192 "Parse this receipt into JSON with merchantName, items[{name, quantity, amountMinor, sourceLine}], taxMinor, tipMinor, discountMinor, totalMinor. Receipt lines:\\n$RECEIPT_LINES" '"response_format": {"type": "json_object"},'
run_test "3) 模拟小票解析" "deepseek-v4-pro" 8192 "Parse this receipt into JSON with merchantName, items[{name, quantity, amountMinor, sourceLine}], taxMinor, tipMinor, discountMinor, totalMinor. Receipt lines:\\n$RECEIPT_LINES" '"response_format": {"type": "json_object"},'

echo "参考判读："
echo "  测1 < 3s 且测2 < 25s     → API 正常，问题在手机侧网络或别处"
echo "  测2/测3 > 60s 或超时     → DeepSeek 生成端慢，需要在 app 里换流式或换模型"
echo "  测1 就很慢(>10s)         → 账号被限流/排队，查看 platform.deepseek.com 用量页"
