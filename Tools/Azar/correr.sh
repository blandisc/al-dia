#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bank="$PWD/Tools/Azar"
work=$(mktemp -d /private/tmp/spendiem-azar.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export CFFIXED_USER_HOME="$work/home" TZ=UTC
mkdir -p "$CFFIXED_USER_HOME/Library/Preferences"
# Reconstruye la pasada original fuera del árbol de trabajo, con el mismo banco.
if [[ ${1:-} == --antes ]]; then
  shift
  mkdir "$work/base"
  GIT_NO_LAZY_FETCH=1 git archive bc7f6aeff502155e518e1a70adfef2631b2c069f \
    Centavo/Model Centavo/Screens Centavo/Theme/MoneyFormat.swift CentavoTests/Vieja \
    Packages/CentavoCore/Sources | tar -xf - -C "$work/base"
  cd "$work/base"
fi
flags=(-sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macosx26.0" -swift-version 6 -Xfrontend -disable-sandbox -j 2 -module-cache-path "$work/cache" -parse-as-library -whole-module-optimization)
swiftc "${flags[@]}" -enable-testing -module-name CentavoCore -emit-module -emit-module-path "$work/CentavoCore.swiftmodule" -emit-library -static Packages/CentavoCore/Sources/CentavoCore/*.swift -o "$work/libCentavoCore.a"
sed '/^enum Store {/,$d' Centavo/Model/Expense.swift > "$work/Expense.swift"
sed -n '1,/^}$/p' Centavo/Model/BudgetStore.swift > "$work/BudgetStore.swift"
{
  echo 'import SwiftUI
import SwiftData
import CentavoCore'
  sed -n '/^enum WalletWatch {/,/^}/p' Centavo/Screens/SettingsView.swift
  sed -n '/^struct SubscriptionLedger {/,/^}/p' Centavo/Screens/SubscriptionViews.swift
  sed -n '/^extension Date.FormatStyle {/,/^}/p' Centavo/Model/AppClock.swift
  echo 'enum HomeModel {'
  sed -n '/    static var originals:/,/^    }/p' Centavo/Screens/Home/HomeModel.swift
  echo '}
enum ExpenseEditorView {'
  sed -n '/    static func setRepeats(/,/^    }/p' Centavo/Screens/ExpenseEditorView.swift
  echo '}'
  sed -n '/^enum ReminderBook {/,/^}/p' Centavo/Model/ChargeNotices.swift
  sed -n '/^func plainAmount(/,/^}/p' Centavo/Screens/Money.swift
} > "$work/Parts.swift"
{
  sed -n '1,/case cloudMoved/p' Centavo/Model/DailyBackup.swift | sed 's/Error, CustomLocalizedStringResourceConvertible, Equatable/Error, Equatable/'
  echo '}'
  sed -n '/    static func noteRestored(/,/^    }/p; /MARK: What goes in/,/MARK: Restoring/p; /either the old data/,/^}/p' Centavo/Model/DailyBackup.swift
} > "$work/DailyBackup.swift"
for model in RestoreJournal MoneyModels; do
  sed "s|URL.applicationSupportDirectory|URL(fileURLWithPath: \"$work/home\")|g" "Centavo/Model/$model.swift" > "$work/$model.swift"
done
app="$work/Azar.app/Contents"
mkdir -p "$app/MacOS"
echo "<plist version='1.0'><dict><key>CFBundleIdentifier</key><string>local.spendiem.azar.$(uuidgen)</string><key>CFBundleExecutable</key><string>Azar</string></dict></plist>" > "$app/Info.plist"
swiftc "${flags[@]}" -I "$work" -L "$work" -lCentavoCore -module-name Azar "$work"/*.swift "$bank"/*.swift Centavo/Theme/MoneyFormat.swift Centavo/Model/{ChargeWays,RepeatSwitch,SubscriptionBook,RecurringExpenses,TodayBudget,PairedSave,FixedExpenses,SetAside,UserCatalog,ExpenseRow,UnreadNotice,CatalogColors,CategoryStyle,CurrencyPreference,PaymentCorrections,DeletedExpense,ExpenseRecorder}.swift -o "$app/MacOS/Azar"
# Algunos entornos sin notificaciones de CoreData repiten el mismo diagnóstico
# por cada save. Mostrarlo una vez con la cuenta, sin perder otros diagnósticos.
run_azar() {
  local result=0
  "$app/MacOS/Azar" "$@" 2>"$work/diagnostics" || result=$?
  awk '
  $0 == "CoreData: error: unable to check registration for posting store changed notification" {
    if (++count > 1) next
  }
  { print }
  END { if (count > 1) print "Avisos de registro de CoreData en total", count }
' "$work/diagnostics" >&2
  return "$result"
}
for point in antes despues; do
  run_azar --cortar "$point"
  run_azar --recuperar "$point"
done
run_azar "$@"
