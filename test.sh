#!/usr/bin/env bash

set -e

API_BASE_URL="https://YOUR_API_GATEWAY_URL"
TMP_DIR="./downloads"
SLEEP_AFTER_UPLOAD=5

mkdir -p "$TMP_DIR"

echo "=============================="
echo " BASE URL: $API_BASE_URL"
echo "=============================="
echo

echo "> Сценарий 1: Загрузка одного документа"

UPLOAD_RESPONSE=$(curl -s -w "\nHTTP_CODE:%{http_code}\n" \
  -X POST "$API_BASE_URL/upload" \
  -H "Content-Type: application/json" \
  -d '{
        "name": "test.pdf",
        "url": "https://pdfobject.com/pdf/sample.pdf"
      }')

echo "$UPLOAD_RESPONSE"
echo "Ожидание обработки..."
sleep "$SLEEP_AFTER_UPLOAD"
echo

echo "> Сценарий 2: Загрузка нескольких документов"

curl -s -X POST "$API_BASE_URL/upload" \
  -H "Content-Type: application/json" \
  -d '{
        "name": "test.jpg",
        "url": "https://github.com/karuncodes/sample-files/blob/main/sample%20image/sample.jpg?raw=true"
      }' > /dev/null

curl -s -X POST "$API_BASE_URL/upload" \
  -H "Content-Type: application/json" \
  -d '{
        "name": "test.txt",
        "url": "https://example-files.online-convert.com/document/txt/example.txt"
      }' > /dev/null

echo "Ожидание обработки..."
sleep "$SLEEP_AFTER_UPLOAD"
sleep "$SLEEP_AFTER_UPLOAD"
echo

echo "> Сценарий 3: Получение списка документов"

DOCUMENTS_JSON=$(curl -s "$API_BASE_URL/documents")
echo "$DOCUMENTS_JSON" | jq .

DOC_ID=$(echo "$DOCUMENTS_JSON" | jq -r '.[0].id')

if [[ "$DOC_ID" == "null" || -z "$DOC_ID" ]]; then
  echo "X Не удалось получить id документа"
  exit 1
fi

echo

echo "> Сценарий 4: Скачивание документа"
echo "Скачиваем $DOC_ID"

curl -s -X GET "$API_BASE_URL/document/$DOC_ID" \
  -o "$TMP_DIR/$DOC_ID"

echo "Файл сохранён в $TMP_DIR/$DOC_ID"
ls -lh "$TMP_DIR/$DOC_ID"
echo

echo "================================="
echo " Все тестовые сценарии выполнены"
echo "================================="
echo
