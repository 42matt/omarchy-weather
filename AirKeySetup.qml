import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A page of its own, shown in place of the weather: why a personal OpenAQ key
// is needed, how to get one, and where it goes. No key ships with the plugin.
Column {
  id: setup
  spacing: Style.space(12)

  // The weather panel.
  property var panel: null
  readonly property var strings: panel.strings
  readonly property var store: panel.airStore
  readonly property color foreground: panel.bar.foreground
  readonly property string fontFamily: panel.bar.fontFamily
  readonly property string signUpUrl: "https://explore.openaq.org/register"

  function back() { panel.airSetupOpen = false }

  // Back to the weather, with the station dropdown open.
  function chooseStation() {
    var panel = setup.panel
    panel.airSetupOpen = false
    panel.pickingStation = true
  }

  function submit() {
    if (keyField.text.trim() === "") return
    store.saveKey(keyField.text)
    keyField.text = ""
  }

  Component.onCompleted: {
    store.findStations(panel.cityPoint(null))
    Qt.callLater(function() { keyField.forceActiveFocus() })
  }

  Keys.onEscapePressed: setup.back()

  Action { iconText: "\u{F004D}"; text: setup.strings.t("setup.back"); onClicked: setup.back() }

  Text {
    textFormat: Text.PlainText
    text: setup.strings.t("setup.title")
    color: setup.foreground
    font.family: setup.fontFamily
    font.pixelSize: Style.font.heading
    font.bold: true
  }

  Body { text: setup.strings.t("setup.intro") }

  Header { text: setup.strings.t("setup.whyTitle") }
  Body { text: setup.strings.t("setup.why") }

  Header { text: setup.strings.t("setup.howTitle") }
  Body { text: setup.strings.t("setup.step1") }
  Action { text: setup.strings.t("setup.signUp") + " ↗"; onClicked: Qt.openUrlExternally(setup.signUpUrl) }
  Body { text: setup.strings.t("setup.step2") }
  Body { text: setup.strings.t("setup.step3") }

  Row {
    width: parent.width
    spacing: Style.space(8)

    TextField {
      id: keyField
      width: parent.width - saveButton.width - parent.spacing
      password: true
      placeholderText: setup.strings.t("setup.placeholder")
      foreground: setup.foreground
      font.family: setup.fontFamily
      onAccepted: setup.submit()
      Keys.onEscapePressed: setup.back()
    }

    Action {
      id: saveButton
      anchors.verticalCenter: parent.verticalCenter
      text: setup.strings.t("setup.save")
      onClicked: setup.submit()
    }
  }

  // ---- How the key is doing.
  Body {
    visible: text !== ""
    text: {
      if (setup.store.error) return setup.strings.t("error." + setup.store.error)
      if (!setup.store.hasKey) return ""
      if (setup.store.loading) return setup.strings.t("station.loading")
      if (setup.store.stations.length > 0)
        return setup.strings.t("setup.savedStations").arg(Commons.I18n.formatNumber(setup.store.stations.length))
      return setup.strings.t("setup.saved")
    }
  }

  Row {
    visible: setup.store.hasKey
    spacing: Style.space(8)

    Action {
      visible: setup.store.stations.length > 0
      text: setup.strings.t("setup.choose")
      onClicked: setup.chooseStation()
    }
    Action { text: setup.strings.t("setup.remove"); onClicked: setup.store.removeKey() }
  }

  PanelSeparator { foreground: setup.foreground }

  Header { text: setup.strings.t("setup.whereTitle") }
  Body { text: setup.strings.t("setup.where") }
  Body {
    color: setup.store.keyringProtection === "plain" ? Commons.Color.warning : setup.foreground
    text: setup.strings.t("setup." + setup.store.keyringProtection)
  }

  component Header: PanelSectionHeader {
    foreground: setup.foreground
    fontFamily: setup.fontFamily
  }

  component Body: Text {
    textFormat: Text.PlainText
    width: setup.width
    wrapMode: Text.Wrap
    color: setup.foreground
    font.family: setup.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component Action: Button {
    bordered: true
    foreground: setup.foreground
    fontFamily: setup.fontFamily
    fontSize: Style.font.bodySmall
  }
}
