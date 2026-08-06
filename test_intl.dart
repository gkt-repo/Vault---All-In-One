import 'package:intl/intl.dart';
import 'package:intl/number_symbols_data.dart';
void main() {
  print(NumberFormat.simpleCurrency().currencySymbol);
  print(numberFormatSymbols.keys.toList());
}
