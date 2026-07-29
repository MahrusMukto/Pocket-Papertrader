import processing.serial.*;
import java.util.ArrayList;

Serial arduinoPort;
String serialPortName = "COM4";
String statusMessage = "Connecting to COM4";

ArrayList<Stock> stocks = new ArrayList<Stock>();
ArrayList<String> activityLog = new ArrayList<String>();

int selectedStockIndex = 0;
int orderQuantity = 1;
int maximumOrderQuantity = 100;
int maximumCandles = 20;

float startingCash = 10000.0;
float cash = 10000.0;
float totalRealizedProfit = 0.0;

boolean portConnected = false;
boolean arduinoReady = false;

int marketUpdateInterval = 900;
int serialUpdateInterval = 250;
int pingInterval = 2000;
int lastMarketUpdateTime = 0;
int lastSerialUpdateTime = 0;
int lastPingTime = 0;
int portReadyTime = 0;
int statusMessageEndTime = 0;

int backgroundColor;
int panelColor;
int panelBorderColor;
int primaryTextColor;
int secondaryTextColor;
int greenColor;
int redColor;
int blueColor;
int yellowColor;

void setup() {
  size(1120, 760);
  smooth(4);
  frameRate(60);
  surface.setTitle("Pocket Paper Trader");

  backgroundColor = color(15, 18, 24);
  panelColor = color(25, 30, 39);
  panelBorderColor = color(54, 62, 76);
  primaryTextColor = color(240, 243, 248);
  secondaryTextColor = color(154, 164, 180);
  greenColor = color(55, 205, 140);
  redColor = color(242, 92, 105);
  blueColor = color(76, 145, 255);
  yellowColor = color(247, 194, 72);

  initializeStocks();
  addActivity("Paper account opened with $10,000.00");
  connectToCom4();
}

void draw() {
  background(backgroundColor);

  if (!portConnected) {
    drawConnectionScreen();
    return;
  }

  updateMarket();
  updateArduinoConnection();
  drawDashboard();
}

void initializeStocks() {
  stocks.add(new Stock("AAPL", "Apple", 214.50, 0.0018, 0.00008));
  stocks.add(new Stock("AMD", "AMD", 168.40, 0.0030, 0.00012));
  stocks.add(new Stock("GOOGL", "Alphabet", 191.20, 0.0021, 0.00010));
  stocks.add(new Stock("NVDA", "NVIDIA", 142.80, 0.0035, 0.00015));
  stocks.add(new Stock("TSLA", "Tesla", 318.60, 0.0042, 0.00005));
  stocks.add(new Stock("MSFT", "Microsoft", 448.30, 0.0017, 0.00009));
}

void connectToCom4() {
  try {
    if (arduinoPort != null) {
      arduinoPort.stop();
    }

    statusMessage = "Connecting to COM4";
    arduinoPort = new Serial(this, serialPortName, 115200);
    arduinoPort.clear();
    arduinoPort.bufferUntil('\n');
    portConnected = true;
    arduinoReady = false;
    portReadyTime = millis() + 2500;
    lastPingTime = 0;
    lastSerialUpdateTime = 0;
    statusMessage = "Connected to COM4. Waiting for ESP32.";
    addActivity("Connected to COM4");
  } catch (Exception error) {
    arduinoPort = null;
    portConnected = false;
    arduinoReady = false;
    statusMessage = "Could not connect to COM4";
    println(error.getMessage());
  }
}

void disconnectPort() {
  if (arduinoPort != null) {
    try {
      arduinoPort.stop();
    } catch (Exception error) {
      println(error.getMessage());
    }
  }

  arduinoPort = null;
  portConnected = false;
  arduinoReady = false;
  statusMessage = "Disconnected from COM4";
}

void updateMarket() {
  if (millis() - lastMarketUpdateTime < marketUpdateInterval) {
    return;
  }

  lastMarketUpdateTime = millis();

  for (Stock stock : stocks) {
    stock.updatePrice();
  }
}

void updateArduinoConnection() {
  if (!portConnected || arduinoPort == null || millis() < portReadyTime) {
    return;
  }

  if (millis() - lastPingTime >= pingInterval) {
    sendSerialLine("PING");
    lastPingTime = millis();
  }

  if (millis() - lastSerialUpdateTime >= serialUpdateInterval) {
    sendSelectedStockData();
    lastSerialUpdateTime = millis();
  }
}

void sendSelectedStockData() {
  if (!portConnected || arduinoPort == null || millis() < portReadyTime) {
    return;
  }

  Stock selectedStock = getSelectedStock();
  float portfolioValue = calculatePortfolioValue();
  String metaLine = "META|" + selectedStock.ticker + "|" + formatSerialNumber(selectedStock.currentPrice) + "|" + formatSerialNumber(selectedStock.getChangePercent()) + "|" + selectedStock.sharesOwned + "|" + orderQuantity + "|" + formatSerialNumber(cash) + "|" + formatSerialNumber(portfolioValue);

  sendSerialLine(metaLine);
  sendSerialLine(selectedStock.buildCandleLine(maximumCandles));
}

void sendSerialLine(String line) {
  if (!portConnected || arduinoPort == null) {
    return;
  }

  try {
    arduinoPort.write(line + "\n");
  } catch (Exception error) {
    println(error.getMessage());
    disconnectPort();
  }
}

void serialEvent(Serial incomingPort) {
  String incomingLine = incomingPort.readStringUntil('\n');

  if (incomingLine == null) {
    return;
  }

  incomingLine = trim(incomingLine);

  if (incomingLine.length() == 0) {
    return;
  }

  println("ESP32: " + incomingLine);

  if (incomingLine.equals("BUY")) {
    executeOrder("BUY");
  } else if (incomingLine.equals("SELL")) {
    executeOrder("SELL");
  } else if (incomingLine.equals("PONG")) {
    arduinoReady = true;
    statusMessage = "ESP32 connected and ready";
    statusMessageEndTime = millis() + 2200;
    sendSelectedStockData();
  }
}

void executeOrder(String action) {
  Stock selectedStock = getSelectedStock();
  float executionPrice = selectedStock.currentPrice;

  if (executionPrice <= 0.0) {
    sendOrderRejected(action, "NO_PRICE");
    showStatus("Order rejected: no price");
    return;
  }

  if (action.equals("BUY")) {
    executeBuyOrder(selectedStock, executionPrice);
  } else if (action.equals("SELL")) {
    executeSellOrder(selectedStock, executionPrice);
  }

  sendSelectedStockData();
}

void executeBuyOrder(Stock selectedStock, float executionPrice) {
  float orderCost = executionPrice * orderQuantity;

  if (orderCost > cash + 0.001) {
    sendOrderRejected("BUY", "NO_CASH");
    showStatus("Not enough paper cash");
    addActivity("BUY rejected for " + selectedStock.ticker + ": insufficient cash");
    return;
  }

  float oldPositionCost = selectedStock.averageCost * selectedStock.sharesOwned;
  int updatedShares = selectedStock.sharesOwned + orderQuantity;

  cash -= orderCost;
  selectedStock.averageCost = (oldPositionCost + orderCost) / updatedShares;
  selectedStock.sharesOwned = updatedShares;

  sendOrderFilled("BUY", selectedStock, executionPrice, 0.0);
  showStatus("Bought " + orderQuantity + " " + selectedStock.ticker);
  addActivity("BUY " + orderQuantity + " " + selectedStock.ticker + " @ " + formatMoney(executionPrice));
}

void executeSellOrder(Stock selectedStock, float executionPrice) {
  if (orderQuantity > selectedStock.sharesOwned) {
    sendOrderRejected("SELL", "NO_SHARES");
    showStatus("Not enough shares to sell");
    addActivity("SELL rejected for " + selectedStock.ticker + ": insufficient shares");
    return;
  }

  float realizedProfit = (executionPrice - selectedStock.averageCost) * orderQuantity;

  cash += executionPrice * orderQuantity;
  selectedStock.sharesOwned -= orderQuantity;
  selectedStock.realizedProfit += realizedProfit;
  totalRealizedProfit += realizedProfit;

  if (selectedStock.sharesOwned == 0) {
    selectedStock.averageCost = 0.0;
  }

  sendOrderFilled("SELL", selectedStock, executionPrice, realizedProfit);
  showStatus("Sold " + orderQuantity + " " + selectedStock.ticker);
  addActivity("SELL " + orderQuantity + " " + selectedStock.ticker + " @ " + formatMoney(executionPrice) + " | P/L " + formatSignedMoney(realizedProfit));
}

void sendOrderFilled(String action, Stock stock, float executionPrice, float realizedProfit) {
  String orderLine = "ORDER|" + action + "|OK|FILLED|" + orderQuantity + "|" + stock.ticker + "|" + formatSerialNumber(executionPrice) + "|" + formatSerialNumber(cash) + "|" + formatSerialNumber(realizedProfit);
  sendSerialLine(orderLine);
}

void sendOrderRejected(String action, String reason) {
  sendSerialLine("ORDER|" + action + "|REJECTED|" + reason);
}

float calculatePortfolioValue() {
  float portfolioValue = cash;

  for (Stock stock : stocks) {
    portfolioValue += stock.currentPrice * stock.sharesOwned;
  }

  return portfolioValue;
}

float calculateUnrealizedProfit() {
  float unrealizedProfit = 0.0;

  for (Stock stock : stocks) {
    unrealizedProfit += (stock.currentPrice - stock.averageCost) * stock.sharesOwned;
  }

  return unrealizedProfit;
}

Stock getSelectedStock() {
  return stocks.get(selectedStockIndex);
}

void changeSelectedStock(int newIndex) {
  if (newIndex < 0 || newIndex >= stocks.size()) {
    return;
  }

  selectedStockIndex = newIndex;
  Stock selectedStock = getSelectedStock();
  showStatus("Selected " + selectedStock.ticker);
  addActivity("Selected " + selectedStock.ticker);
  sendSelectedStockData();
}

void changeOrderQuantity(int amount) {
  orderQuantity = constrain(orderQuantity + amount, 1, maximumOrderQuantity);
  showStatus("Order quantity: " + orderQuantity);
  sendSelectedStockData();
}

void resetPaperAccount() {
  cash = startingCash;
  totalRealizedProfit = 0.0;
  orderQuantity = 1;

  for (Stock stock : stocks) {
    stock.sharesOwned = 0;
    stock.averageCost = 0.0;
    stock.realizedProfit = 0.0;
  }

  activityLog.clear();
  addActivity("Paper account reset to $10,000.00");
  showStatus("Paper account reset");
  sendSelectedStockData();
}

void drawConnectionScreen() {
  fill(primaryTextColor);
  textAlign(CENTER, CENTER);
  textSize(36);
  text("POCKET PAPER TRADER", width / 2, height / 2 - 100);

  fill(redColor);
  textSize(20);
  text(statusMessage, width / 2, height / 2 - 30);

  fill(secondaryTextColor);
  textSize(14);
  text("Make sure the ESP32 is connected as COM4.", width / 2, height / 2 + 10);
  text("Close Arduino Serial Monitor before reconnecting.", width / 2, height / 2 + 35);

  drawButton(width / 2 - 100, height / 2 + 75, 200, 50, "RECONNECT COM4", blueColor, isInside(width / 2 - 100, height / 2 + 75, 200, 50));

  fill(secondaryTextColor);
  textSize(12);
  text("Press C to reconnect.", width / 2, height / 2 + 150);
}

void drawDashboard() {
  drawHeader();
  drawStockSelector();
  drawChartPanel();
  drawOrderPanel();
  drawPortfolioPanel();
  drawActivityPanel();
  drawFooter();
}

void drawHeader() {
  fill(primaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(28);
  text("POCKET PAPER TRADER", 34, 38);

  fill(secondaryTextColor);
  textSize(13);
  text("ESP32 + Processing 4", 35, 65);

  fill(arduinoReady ? greenColor : yellowColor);
  ellipse(width - 280, 39, 10, 10);

  fill(primaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(13);
  text(arduinoReady ? "ESP32 READY" : "CONNECTING", width - 264, 39);

  fill(secondaryTextColor);
  textSize(11);
  text(serialPortName, width - 264, 60);

  drawButton(width - 118, 23, 84, 34, "DISCONNECT", redColor, isInside(width - 118, 23, 84, 34));
}

void drawStockSelector() {
  int startX = 34;
  int yPosition = 94;
  int buttonWidth = 112;
  int buttonHeight = 42;
  int gap = 8;

  for (int stockIndex = 0; stockIndex < stocks.size(); stockIndex++) {
    int xPosition = startX + stockIndex * (buttonWidth + gap);
    Stock stock = stocks.get(stockIndex);
    boolean selected = stockIndex == selectedStockIndex;
    boolean hovered = isInside(xPosition, yPosition, buttonWidth, buttonHeight);

    stroke(selected ? blueColor : panelBorderColor);
    strokeWeight(selected ? 2 : 1);
    fill(selected ? color(39, 62, 97) : hovered ? color(35, 42, 55) : panelColor);
    rect(xPosition, yPosition, buttonWidth, buttonHeight, 8);

    noStroke();
    fill(primaryTextColor);
    textAlign(CENTER, CENTER);
    textSize(15);
    text(stock.ticker, xPosition + buttonWidth / 2, yPosition + 14);

    fill(stock.getChangePercent() >= 0.0 ? greenColor : redColor);
    textSize(11);
    text(formatSignedPercent(stock.getChangePercent()), xPosition + buttonWidth / 2, yPosition + 30);
  }
}

void drawChartPanel() {
  int panelX = 34;
  int panelY = 154;
  int panelWidth = 720;
  int panelHeight = 365;

  drawPanel(panelX, panelY, panelWidth, panelHeight);

  Stock stock = getSelectedStock();

  fill(primaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(28);
  text(stock.ticker, panelX + 24, panelY + 35);

  fill(secondaryTextColor);
  textSize(14);
  text(stock.companyName, panelX + 24, panelY + 62);

  fill(primaryTextColor);
  textAlign(RIGHT, CENTER);
  textSize(30);
  text(formatMoney(stock.currentPrice), panelX + panelWidth - 24, panelY + 36);

  fill(stock.getChangePercent() >= 0.0 ? greenColor : redColor);
  textSize(14);
  text(formatSignedPercent(stock.getChangePercent()), panelX + panelWidth - 24, panelY + 64);

  drawCandlestickChart(stock, panelX + 24, panelY + 92, panelWidth - 48, panelHeight - 120);
}

void drawCandlestickChart(Stock stock, int chartX, int chartY, int chartWidth, int chartHeight) {
  ArrayList<Candle> visibleCandles = stock.getVisibleCandles(maximumCandles);
  float minimumPrice = visibleCandles.get(0).lowPrice;
  float maximumPrice = visibleCandles.get(0).highPrice;

  for (Candle candle : visibleCandles) {
    minimumPrice = min(minimumPrice, candle.lowPrice);
    maximumPrice = max(maximumPrice, candle.highPrice);
  }

  float pricePadding = max(0.01, (maximumPrice - minimumPrice) * 0.12);
  minimumPrice -= pricePadding;
  maximumPrice += pricePadding;

  stroke(color(43, 50, 63));
  strokeWeight(1);

  for (int gridLine = 0; gridLine <= 4; gridLine++) {
    float gridY = map(gridLine, 0, 4, chartY, chartY + chartHeight);
    float gridPrice = map(gridLine, 0, 4, maximumPrice, minimumPrice);

    line(chartX, gridY, chartX + chartWidth, gridY);
    fill(secondaryTextColor);
    noStroke();
    textAlign(RIGHT, CENTER);
    textSize(10);
    text("$" + nf(gridPrice, 0, 2), chartX + chartWidth - 4, gridY - 8);
    stroke(color(43, 50, 63));
  }

  float candleStep = chartWidth / float(visibleCandles.size());
  float candleWidth = max(4, candleStep * 0.52);

  for (int candleIndex = 0; candleIndex < visibleCandles.size(); candleIndex++) {
    Candle candle = visibleCandles.get(candleIndex);
    float candleX = chartX + (candleIndex + 0.5) * candleStep;
    float highY = map(candle.highPrice, minimumPrice, maximumPrice, chartY + chartHeight, chartY);
    float lowY = map(candle.lowPrice, minimumPrice, maximumPrice, chartY + chartHeight, chartY);
    float openY = map(candle.openPrice, minimumPrice, maximumPrice, chartY + chartHeight, chartY);
    float closeY = map(candle.closePrice, minimumPrice, maximumPrice, chartY + chartHeight, chartY);
    boolean bullish = candle.closePrice >= candle.openPrice;
    int candleColor = bullish ? greenColor : redColor;
    float bodyTop = min(openY, closeY);
    float bodyHeight = max(2, abs(closeY - openY));

    stroke(candleColor);
    strokeWeight(1.5);
    line(candleX, highY, candleX, lowY);
    noStroke();
    fill(candleColor);
    rect(candleX - candleWidth / 2, bodyTop, candleWidth, bodyHeight, 2);
  }
}

void drawOrderPanel() {
  int panelX = 774;
  int panelY = 154;
  int panelWidth = 312;
  int panelHeight = 365;

  drawPanel(panelX, panelY, panelWidth, panelHeight);

  Stock stock = getSelectedStock();
  float estimatedValue = stock.currentPrice * orderQuantity;

  fill(primaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(19);
  text("ORDER", panelX + 22, panelY + 30);

  fill(secondaryTextColor);
  textSize(12);
  text("Use the ESP32 buttons or click below", panelX + 22, panelY + 53);
  text("QUANTITY", panelX + 22, panelY + 92);

  drawButton(panelX + 22, panelY + 109, 56, 44, "-", panelBorderColor, isInside(panelX + 22, panelY + 109, 56, 44));

  fill(color(19, 23, 30));
  stroke(panelBorderColor);
  strokeWeight(1);
  rect(panelX + 88, panelY + 109, 136, 44, 7);

  noStroke();
  fill(primaryTextColor);
  textAlign(CENTER, CENTER);
  textSize(20);
  text(orderQuantity, panelX + 156, panelY + 131);

  drawButton(panelX + 234, panelY + 109, 56, 44, "+", panelBorderColor, isInside(panelX + 234, panelY + 109, 56, 44));

  fill(secondaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(12);
  text("ESTIMATED VALUE", panelX + 22, panelY + 184);
  text("SHARES OWNED", panelX + 22, panelY + 211);

  fill(primaryTextColor);
  textAlign(RIGHT, CENTER);
  textSize(15);
  text(formatMoney(estimatedValue), panelX + panelWidth - 22, panelY + 184);
  text(stock.sharesOwned, panelX + panelWidth - 22, panelY + 211);

  drawButton(panelX + 22, panelY + 244, 126, 54, "BUY", greenColor, isInside(panelX + 22, panelY + 244, 126, 54));
  drawButton(panelX + 164, panelY + 244, 126, 54, "SELL", redColor, isInside(panelX + 164, panelY + 244, 126, 54));

  fill(secondaryTextColor);
  textAlign(CENTER, CENTER);
  textSize(11);
  text("B: Buy | S: Sell | Arrows: Quantity", panelX + panelWidth / 2, panelY + 329);
}

void drawPortfolioPanel() {
  int panelX = 34;
  int panelY = 539;
  int panelWidth = 720;
  int panelHeight = 152;

  drawPanel(panelX, panelY, panelWidth, panelHeight);

  float portfolioValue = calculatePortfolioValue();
  float totalReturn = portfolioValue - startingCash;
  float unrealizedProfit = calculateUnrealizedProfit();

  drawMetric(panelX + 24, panelY + 24, "PORTFOLIO VALUE", formatMoney(portfolioValue), totalReturn >= 0.0 ? greenColor : redColor);
  drawMetric(panelX + 200, panelY + 24, "PAPER CASH", formatMoney(cash), primaryTextColor);
  drawMetric(panelX + 376, panelY + 24, "TOTAL RETURN", formatSignedMoney(totalReturn), totalReturn >= 0.0 ? greenColor : redColor);
  drawMetric(panelX + 552, panelY + 24, "UNREALIZED", formatSignedMoney(unrealizedProfit), unrealizedProfit >= 0.0 ? greenColor : redColor);

  stroke(panelBorderColor);
  line(panelX + 24, panelY + 86, panelX + panelWidth - 24, panelY + 86);

  fill(secondaryTextColor);
  noStroke();
  textAlign(LEFT, CENTER);
  textSize(12);
  text("REALIZED P/L", panelX + 24, panelY + 116);

  fill(totalRealizedProfit >= 0.0 ? greenColor : redColor);
  textSize(15);
  text(formatSignedMoney(totalRealizedProfit), panelX + 122, panelY + 116);

  drawButton(panelX + panelWidth - 154, panelY + 99, 130, 34, "RESET ACCOUNT", yellowColor, isInside(panelX + panelWidth - 154, panelY + 99, 130, 34));
}

void drawActivityPanel() {
  int panelX = 774;
  int panelY = 539;
  int panelWidth = 312;
  int panelHeight = 152;

  drawPanel(panelX, panelY, panelWidth, panelHeight);

  fill(primaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(16);
  text("ACTIVITY", panelX + 20, panelY + 24);

  int visibleItems = min(activityLog.size(), 4);

  for (int itemIndex = 0; itemIndex < visibleItems; itemIndex++) {
    String activity = activityLog.get(activityLog.size() - 1 - itemIndex);
    fill(itemIndex == 0 ? primaryTextColor : secondaryTextColor);
    textSize(11);
    text(shortenText(activity, 42), panelX + 20, panelY + 51 + itemIndex * 22);
  }
}

void drawFooter() {
  String footerMessage = statusMessage;

  if (statusMessageEndTime <= millis() && arduinoReady) {
    footerMessage = "Left ESP32 button: BUY | Right ESP32 button: SELL";
  }

  fill(statusMessageEndTime > millis() ? primaryTextColor : secondaryTextColor);
  textAlign(CENTER, CENTER);
  textSize(12);
  text(footerMessage, width / 2, 726);
}

void drawMetric(int xPosition, int yPosition, String label, String value, int valueColor) {
  fill(secondaryTextColor);
  textAlign(LEFT, CENTER);
  textSize(11);
  text(label, xPosition, yPosition);

  fill(valueColor);
  textSize(17);
  text(value, xPosition, yPosition + 27);
}

void drawPanel(int xPosition, int yPosition, int panelWidth, int panelHeight) {
  fill(panelColor);
  stroke(panelBorderColor);
  strokeWeight(1);
  rect(xPosition, yPosition, panelWidth, panelHeight, 12);
}

void drawButton(int xPosition, int yPosition, int buttonWidth, int buttonHeight, String label, int accentColor, boolean hovered) {
  int fillColor = hovered ? lerpColor(panelColor, accentColor, 0.28) : color(31, 37, 48);

  fill(fillColor);
  stroke(accentColor);
  strokeWeight(1);
  rect(xPosition, yPosition, buttonWidth, buttonHeight, 7);

  noStroke();
  fill(primaryTextColor);
  textAlign(CENTER, CENTER);
  textSize(12);
  text(label, xPosition + buttonWidth / 2, yPosition + buttonHeight / 2);
}

boolean isInside(int xPosition, int yPosition, int objectWidth, int objectHeight) {
  return mouseX >= xPosition && mouseX <= xPosition + objectWidth && mouseY >= yPosition && mouseY <= yPosition + objectHeight;
}

void mousePressed() {
  if (!portConnected) {
    if (isInside(width / 2 - 100, height / 2 + 75, 200, 50)) {
      connectToCom4();
    }

    return;
  }

  if (isInside(width - 118, 23, 84, 34)) {
    disconnectPort();
    return;
  }

  int startX = 34;
  int stockY = 94;
  int stockButtonWidth = 112;
  int stockButtonHeight = 42;
  int stockGap = 8;

  for (int stockIndex = 0; stockIndex < stocks.size(); stockIndex++) {
    int stockX = startX + stockIndex * (stockButtonWidth + stockGap);

    if (isInside(stockX, stockY, stockButtonWidth, stockButtonHeight)) {
      changeSelectedStock(stockIndex);
      return;
    }
  }

  int orderPanelX = 774;
  int orderPanelY = 154;

  if (isInside(orderPanelX + 22, orderPanelY + 109, 56, 44)) {
    changeOrderQuantity(-1);
    return;
  }

  if (isInside(orderPanelX + 234, orderPanelY + 109, 56, 44)) {
    changeOrderQuantity(1);
    return;
  }

  if (isInside(orderPanelX + 22, orderPanelY + 244, 126, 54)) {
    executeOrder("BUY");
    return;
  }

  if (isInside(orderPanelX + 164, orderPanelY + 244, 126, 54)) {
    executeOrder("SELL");
    return;
  }

  if (isInside(600, 638, 130, 34)) {
    resetPaperAccount();
  }
}

void keyPressed() {
  if (!portConnected) {
    if (key == 'c' || key == 'C') {
      connectToCom4();
    }

    return;
  }

  if (key == 'b' || key == 'B') {
    executeOrder("BUY");
  } else if (key == 's' || key == 'S') {
    executeOrder("SELL");
  } else if (keyCode == LEFT || key == '-') {
    changeOrderQuantity(-1);
  } else if (keyCode == RIGHT || key == '+' || key == '=') {
    changeOrderQuantity(1);
  } else if (key >= '1' && key <= '6') {
    changeSelectedStock(key - '1');
  } else if (key == 'r' || key == 'R') {
    resetPaperAccount();
  } else if (key == 'd' || key == 'D') {
    disconnectPort();
  }
}

void showStatus(String message) {
  statusMessage = message;
  statusMessageEndTime = millis() + 2400;
}

void addActivity(String activity) {
  activityLog.add(activity);

  while (activityLog.size() > 30) {
    activityLog.remove(0);
  }
}

String formatMoney(float amount) {
  return "$" + nf(amount, 0, 2);
}

String formatSignedMoney(float amount) {
  if (amount >= 0.0) {
    return "+$" + nf(amount, 0, 2);
  }

  return "-$" + nf(abs(amount), 0, 2);
}

String formatSignedPercent(float amount) {
  if (amount >= 0.0) {
    return "+" + nf(amount, 0, 2) + "%";
  }

  return nf(amount, 0, 2) + "%";
}

String formatSerialNumber(float number) {
  return nf(number, 0, 2);
}

String shortenText(String textValue, int maximumLength) {
  if (textValue.length() <= maximumLength) {
    return textValue;
  }

  return textValue.substring(0, maximumLength - 3) + "...";
}

class Stock {
  String ticker;
  String companyName;
  float previousClose;
  float currentPrice;
  float averageCost = 0.0;
  float realizedProfit = 0.0;
  float volatility;
  float drift;
  int sharesOwned = 0;
  int ticksInCurrentCandle = 0;
  int ticksPerCandle = 5;
  float liveOpen;
  float liveHigh;
  float liveLow;
  ArrayList<Candle> candles = new ArrayList<Candle>();

  Stock(String tickerValue, String companyNameValue, float startingPrice, float volatilityValue, float driftValue) {
    ticker = tickerValue;
    companyName = companyNameValue;
    previousClose = startingPrice;
    currentPrice = startingPrice;
    volatility = volatilityValue;
    drift = driftValue;
    generateStartingCandles(startingPrice);
    startLiveCandle();
  }

  void generateStartingCandles(float startingPrice) {
    float generatedPrice = startingPrice * random(0.97, 1.03);

    for (int candleIndex = 0; candleIndex < maximumCandles - 1; candleIndex++) {
      float openPrice = generatedPrice;
      float closeMove = drift * 2.0 + randomGaussian() * volatility * 1.8;
      float closePrice = max(0.01, openPrice * (1.0 + closeMove));
      float upperRange = random(0.0004, volatility * 2.3 + 0.0005);
      float lowerRange = random(0.0004, volatility * 2.3 + 0.0005);
      float highPrice = max(openPrice, closePrice) * (1.0 + upperRange);
      float lowPrice = min(openPrice, closePrice) * (1.0 - lowerRange);

      candles.add(new Candle(openPrice, highPrice, lowPrice, closePrice));
      generatedPrice = closePrice;
    }

    currentPrice = generatedPrice;
  }

  void startLiveCandle() {
    liveOpen = currentPrice;
    liveHigh = currentPrice;
    liveLow = currentPrice;
    ticksInCurrentCandle = 0;
  }

  void updatePrice() {
    float percentageMove = drift + randomGaussian() * volatility;
    float updatedPrice = max(0.01, currentPrice * (1.0 + percentageMove));

    currentPrice = updatedPrice;
    liveHigh = max(liveHigh, currentPrice);
    liveLow = min(liveLow, currentPrice);
    ticksInCurrentCandle++;

    if (ticksInCurrentCandle >= ticksPerCandle) {
      candles.add(new Candle(liveOpen, liveHigh, liveLow, currentPrice));

      while (candles.size() > maximumCandles - 1) {
        candles.remove(0);
      }

      startLiveCandle();
    }
  }

  float getChangePercent() {
    if (previousClose <= 0.0) {
      return 0.0;
    }

    return ((currentPrice - previousClose) / previousClose) * 100.0;
  }

  ArrayList<Candle> getVisibleCandles(int requestedCount) {
    ArrayList<Candle> visibleCandles = new ArrayList<Candle>();
    int completedCount = min(candles.size(), requestedCount - 1);
    int startIndex = max(0, candles.size() - completedCount);

    for (int candleIndex = startIndex; candleIndex < candles.size(); candleIndex++) {
      visibleCandles.add(candles.get(candleIndex));
    }

    visibleCandles.add(new Candle(liveOpen, liveHigh, liveLow, currentPrice));

    while (visibleCandles.size() > requestedCount) {
      visibleCandles.remove(0);
    }

    return visibleCandles;
  }

  String buildCandleLine(int requestedCount) {
    ArrayList<Candle> visibleCandles = getVisibleCandles(requestedCount);
    StringBuilder candlePayload = new StringBuilder();

    for (int candleIndex = 0; candleIndex < visibleCandles.size(); candleIndex++) {
      Candle candle = visibleCandles.get(candleIndex);

      if (candleIndex > 0) {
        candlePayload.append(";");
      }

      candlePayload.append(formatSerialNumber(candle.openPrice));
      candlePayload.append(",");
      candlePayload.append(formatSerialNumber(candle.highPrice));
      candlePayload.append(",");
      candlePayload.append(formatSerialNumber(candle.lowPrice));
      candlePayload.append(",");
      candlePayload.append(formatSerialNumber(candle.closePrice));
    }

    return "CANDLES|" + visibleCandles.size() + "|" + candlePayload.toString();
  }
}

class Candle {
  float openPrice;
  float highPrice;
  float lowPrice;
  float closePrice;

  Candle(float openValue, float highValue, float lowValue, float closeValue) {
    openPrice = openValue;
    highPrice = highValue;
    lowPrice = lowValue;
    closePrice = closeValue;
  }
}
