#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

const int oledSda = 22;
const int oledScl = 23;
const int leftButtonPin = 21;
const int rightButtonPin = 19;
const int buzzerPin = 18;
const int screenWidth = 128;
const int screenHeight = 64;
const int oledReset = -1;
const int oledAddress = 0x3C;
const int maxCandles = 20;
const unsigned long debounceDelay = 180;

Adafruit_SSD1306 display(screenWidth, screenHeight, &Wire, oledReset);

struct Candle {
  float open;
  float high;
  float low;
  float close;
};

Candle candles[maxCandles];

String ticker = "WAIT";
String serialLine = "";
String messageTitle = "";
String messageLineOne = "";
String messageLineTwo = "";
String messageLineThree = "";

float currentPrice = 0.0;
float changePercent = 0.0;
float cash = 10000.0;
float portfolioValue = 10000.0;

int sharesOwned = 0;
int orderQuantity = 1;
int candleCount = 0;

bool previousLeftButtonState = HIGH;
bool previousRightButtonState = HIGH;

unsigned long lastLeftButtonTime = 0;
unsigned long lastRightButtonTime = 0;
unsigned long messageEndTime = 0;

void setup() {
  Serial.setRxBufferSize(2048);
  Serial.begin(115200);
  pinMode(leftButtonPin, INPUT_PULLUP);
  pinMode(rightButtonPin, INPUT_PULLUP);
  pinMode(buzzerPin, OUTPUT);
  Wire.begin(oledSda, oledScl);
  bool displayStarted = display.begin(SSD1306_SWITCHCAPVCC, oledAddress, true, false);

  if (!displayStarted) {
    while (true) {
      delay(1000);
    }
  }

  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  drawStartupScreen();
}

void loop() {
  readSerial();
  readButtons();

  if (millis() < messageEndTime) {
    drawMessageScreen();
  } else {
    drawTradingScreen();
  }
}

void readSerial() {
  while (Serial.available() > 0) {
    char incomingCharacter = Serial.read();

    if (incomingCharacter == '\n') {
      serialLine.trim();

      if (serialLine.length() > 0) {
        processSerialLine(serialLine);
      }

      serialLine = "";
    } else if (incomingCharacter != '\r') {
      if (serialLine.length() < 1900) {
        serialLine += incomingCharacter;
      } else {
        serialLine = "";
      }
    }
  }
}

void processSerialLine(const String &line) {
  if (line.startsWith("META|")) {
    processMetaLine(line);
  } else if (line.startsWith("CANDLES|")) {
    processCandleLine(line);
  } else if (line.startsWith("ORDER|")) {
    processOrderLine(line);
  } else if (line == "PING") {
    Serial.println("PONG");
  }
}

void processMetaLine(const String &line) {
  ticker = getField(line, '|', 1);
  currentPrice = getField(line, '|', 2).toFloat();
  changePercent = getField(line, '|', 3).toFloat();
  sharesOwned = getField(line, '|', 4).toInt();
  orderQuantity = getField(line, '|', 5).toInt();
  cash = getField(line, '|', 6).toFloat();
  portfolioValue = getField(line, '|', 7).toFloat();
}

void processCandleLine(const String &line) {
  int requestedCandleCount = getField(line, '|', 1).toInt();
  String candlePayload = getField(line, '|', 2);
  candleCount = parseCandles(candlePayload, requestedCandleCount);
}

void processOrderLine(const String &line) {
  String action = getField(line, '|', 1);
  String result = getField(line, '|', 2);
  String reason = getField(line, '|', 3);

  if (result == "OK") {
    int filledQuantity = getField(line, '|', 4).toInt();
    String filledTicker = getField(line, '|', 5);
    float filledPrice = getField(line, '|', 6).toFloat();
    float updatedCash = getField(line, '|', 7).toFloat();
    float realizedProfit = getField(line, '|', 8).toFloat();

    cash = updatedCash;
    messageTitle = action + " FILLED";
    messageLineOne = String(filledQuantity) + " " + filledTicker;
    messageLineTwo = "AT $" + String(filledPrice, 2);

    if (action == "BUY") {
      messageLineThree = "CASH $" + formatCompactMoney(updatedCash);
      playBuySound();
    } else {
      messageLineThree = "P/L " + formatSignedMoney(realizedProfit);
      playSellSound();
    }

    messageEndTime = millis() + 2200;
  } else {
    messageTitle = "ORDER REJECTED";
    messageLineThree = "";

    if (reason == "NO_CASH") {
      messageLineOne = "NOT ENOUGH";
      messageLineTwo = "PAPER CASH";
    } else if (reason == "NO_SHARES") {
      messageLineOne = "NOT ENOUGH";
      messageLineTwo = "SHARES";
    } else if (reason == "NO_PRICE") {
      messageLineOne = "NO STOCK";
      messageLineTwo = "PRICE";
    } else {
      messageLineOne = "PLEASE";
      messageLineTwo = "TRY AGAIN";
    }

    playErrorSound();
    messageEndTime = millis() + 2200;
  }
}

String getField(const String &line, char delimiter, int fieldNumber) {
  int currentField = 0;
  int fieldStart = 0;

  for (int characterIndex = 0; characterIndex <= line.length(); characterIndex++) {
    bool reachedDelimiter = characterIndex == line.length() || line.charAt(characterIndex) == delimiter;

    if (reachedDelimiter) {
      if (currentField == fieldNumber) {
        return line.substring(fieldStart, characterIndex);
      }

      currentField++;
      fieldStart = characterIndex + 1;
    }
  }

  return "";
}

int parseCandles(const String &candlePayload, int requestedCandleCount) {
  int safeCandleCount = constrain(requestedCandleCount, 0, maxCandles);
  int parsedCandleCount = 0;
  int segmentStart = 0;

  while (parsedCandleCount < safeCandleCount && segmentStart < candlePayload.length()) {
    int segmentEnd = candlePayload.indexOf(';', segmentStart);

    if (segmentEnd == -1) {
      segmentEnd = candlePayload.length();
    }

    String candleSegment = candlePayload.substring(segmentStart, segmentEnd);
    float openPrice;
    float highPrice;
    float lowPrice;
    float closePrice;
    int parsedValues = sscanf(candleSegment.c_str(), "%f,%f,%f,%f", &openPrice, &highPrice, &lowPrice, &closePrice);

    if (parsedValues == 4) {
      candles[parsedCandleCount].open = openPrice;
      candles[parsedCandleCount].high = highPrice;
      candles[parsedCandleCount].low = lowPrice;
      candles[parsedCandleCount].close = closePrice;
      parsedCandleCount++;
    }

    segmentStart = segmentEnd + 1;
  }

  return parsedCandleCount;
}

void readButtons() {
  bool currentLeftButtonState = digitalRead(leftButtonPin);
  bool currentRightButtonState = digitalRead(rightButtonPin);
  unsigned long currentTime = millis();
  bool leftButtonPressed = currentLeftButtonState == LOW && previousLeftButtonState == HIGH && currentTime - lastLeftButtonTime >= debounceDelay;
  bool rightButtonPressed = currentRightButtonState == LOW && previousRightButtonState == HIGH && currentTime - lastRightButtonTime >= debounceDelay;

  if (leftButtonPressed) {
    lastLeftButtonTime = currentTime;
    sendOrder("BUY");
  }

  if (rightButtonPressed) {
    lastRightButtonTime = currentTime;
    sendOrder("SELL");
  }

  previousLeftButtonState = currentLeftButtonState;
  previousRightButtonState = currentRightButtonState;
}

void sendOrder(const String &action) {
  if (ticker == "WAIT" || currentPrice <= 0.0) {
    messageTitle = "NOT READY";
    messageLineOne = "SELECT STOCK";
    messageLineTwo = "IN PROCESSING";
    messageLineThree = "";
    playErrorSound();
    messageEndTime = millis() + 1800;
    return;
  }

  Serial.println(action);
  messageTitle = action + " SENT";
  messageLineOne = String(orderQuantity) + " " + ticker;
  messageLineTwo = "AT $" + String(currentPrice, 2);
  messageLineThree = "PAPER TRADE";
  tone(buzzerPin, 900, 80);
  messageEndTime = millis() + 900;
}

void drawStartupScreen() {
  display.clearDisplay();
  display.setTextSize(1);
  display.setCursor(19, 12);
  display.print("POCKET TRADER");
  display.setCursor(15, 29);
  display.print("OPEN PROCESSING");
  display.setCursor(34, 46);
  display.print("WAITING...");
  display.display();
}

void drawTradingScreen() {
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(1);
  display.setCursor(0, 0);
  display.print(ticker);
  drawRightAlignedText("$" + String(currentPrice, 2), 0);
  drawRightAlignedText(formatSignedNumber(changePercent) + "%", 8);

  if (candleCount > 0) {
    drawCandlestickChart(0, 17, 128, 29);
  } else {
    display.setCursor(23, 29);
    display.print("NO CHART DATA");
  }

  display.setCursor(0, 48);
  display.print("OWN:");
  display.print(sharesOwned);
  drawCenteredText("Q:" + String(orderQuantity), 48);
  drawRightAlignedText("$" + formatCompactMoney(portfolioValue), 48);
  display.setCursor(0, 57);
  display.print("BUY");
  drawCenteredText("PAPER", 57);
  drawRightAlignedText("SELL", 57);
  display.display();
}

void drawCandlestickChart(int chartX, int chartY, int chartWidth, int chartHeight) {
  float minimumPrice = candles[0].low;
  float maximumPrice = candles[0].high;

  for (int candleIndex = 1; candleIndex < candleCount; candleIndex++) {
    minimumPrice = min(minimumPrice, candles[candleIndex].low);
    maximumPrice = max(maximumPrice, candles[candleIndex].high);
  }

  if (maximumPrice - minimumPrice < 0.0001) {
    maximumPrice += 1.0;
    minimumPrice -= 1.0;
  }

  float horizontalStep = (float)chartWidth / candleCount;
  int candleBodyWidth = max(2, (int)(horizontalStep * 0.55));

  for (int candleIndex = 0; candleIndex < candleCount; candleIndex++) {
    Candle currentCandle = candles[candleIndex];
    int candleX = chartX + (int)((candleIndex + 0.5) * horizontalStep);
    int highY = priceToY(currentCandle.high, minimumPrice, maximumPrice, chartY, chartHeight);
    int lowY = priceToY(currentCandle.low, minimumPrice, maximumPrice, chartY, chartHeight);
    int openY = priceToY(currentCandle.open, minimumPrice, maximumPrice, chartY, chartHeight);
    int closeY = priceToY(currentCandle.close, minimumPrice, maximumPrice, chartY, chartHeight);
    display.drawLine(candleX, highY, candleX, lowY, SSD1306_WHITE);

    int bodyTop = min(openY, closeY);
    int bodyBottom = max(openY, closeY);
    int bodyHeight = max(1, bodyBottom - bodyTop);
    bool bullish = currentCandle.close >= currentCandle.open;

    if (bullish) {
      display.fillRect(candleX - candleBodyWidth / 2, bodyTop, candleBodyWidth, bodyHeight, SSD1306_WHITE);
    } else {
      display.drawRect(candleX - candleBodyWidth / 2, bodyTop, candleBodyWidth, bodyHeight, SSD1306_WHITE);
    }
  }
}

int priceToY(float price, float minimumPrice, float maximumPrice, int chartY, int chartHeight) {
  float normalizedPrice = (price - minimumPrice) / (maximumPrice - minimumPrice);
  int resultY = chartY + chartHeight - 1 - (int)(normalizedPrice * (chartHeight - 1));
  return constrain(resultY, chartY, chartY + chartHeight - 1);
}

void drawMessageScreen() {
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(1);
  drawCenteredText(messageTitle, 5);
  display.drawLine(8, 16, 119, 16, SSD1306_WHITE);
  drawCenteredText(messageLineOne, 24);
  drawCenteredText(messageLineTwo, 36);
  drawCenteredText(messageLineThree, 50);
  display.display();
}

void drawCenteredText(const String &text, int yPosition) {
  int16_t textX;
  int16_t textY;
  uint16_t textWidth;
  uint16_t textHeight;
  display.getTextBounds(text, 0, yPosition, &textX, &textY, &textWidth, &textHeight);
  int xPosition = (screenWidth - textWidth) / 2;
  display.setCursor(max(0, xPosition), yPosition);
  display.print(text);
}

void drawRightAlignedText(const String &text, int yPosition) {
  int16_t textX;
  int16_t textY;
  uint16_t textWidth;
  uint16_t textHeight;
  display.getTextBounds(text, 0, yPosition, &textX, &textY, &textWidth, &textHeight);
  display.setCursor(screenWidth - textWidth, yPosition);
  display.print(text);
}

String formatSignedNumber(float number) {
  if (number >= 0.0) {
    return "+" + String(number, 2);
  }

  return String(number, 2);
}

String formatSignedMoney(float number) {
  if (number >= 0.0) {
    return "+$" + String(number, 2);
  }

  return "-$" + String(abs(number), 2);
}

String formatCompactMoney(float amount) {
  float absoluteAmount = abs(amount);

  if (absoluteAmount >= 1000000.0) {
    return String(amount / 1000000.0, 1) + "M";
  }

  if (absoluteAmount >= 1000.0) {
    return String(amount / 1000.0, 1) + "K";
  }

  return String(amount, 0);
}

void playBuySound() {
  tone(buzzerPin, 900, 90);
  delay(110);
  tone(buzzerPin, 1300, 130);
}

void playSellSound() {
  tone(buzzerPin, 1300, 90);
  delay(110);
  tone(buzzerPin, 850, 130);
}

void playErrorSound() {
  tone(buzzerPin, 260, 230);
}