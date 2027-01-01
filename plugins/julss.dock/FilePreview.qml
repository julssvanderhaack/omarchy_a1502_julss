import QtQuick
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import "FolderModel.js" as FolderModel

// A file as macOS's stacks show it: what is in it when that can be drawn, a
// picture, a page or a frame, and the icon of what it is until then or if not.
Item {
  id: root

  property var dock: null
  property var entry: null
  // One of a stack in the dock: resting on the bottom of its box, and with
  // square corners, which at that size look the same and draw with the rest of
  // the icons instead of on a layer of their own.
  property bool piled: false
  // Device pixels to load it at.
  property int pixels: Math.ceil(Math.max(width, height) * Screen.devicePixelRatio)
  readonly property string picture: dock && entry ? dock.thumbs[FolderModel.pictureKey(entry)] || "" : ""
  readonly property bool pictured: !!thumb && thumb.status === Image.Ready

  function ask() {
    if (root.dock && root.entry && FolderModel.canPicture(root.entry)) root.dock.wantThumb(root.entry)
  }
  onEntryChanged: ask()
  Component.onCompleted: ask()

  readonly property Item thumb: piled ? flat : rounded.item ? rounded.item.image : null
  readonly property real fit: thumb && thumb.implicitWidth > 0 && thumb.implicitHeight > 0 ? Math.min(1, width / thumb.implicitWidth, height / thumb.implicitHeight) : 0
  readonly property real shownWidth: thumb ? Math.round(thumb.implicitWidth * fit) : 0
  readonly property real shownHeight: thumb ? Math.round(thumb.implicitHeight * fit) : 0

  Image {
    anchors.fill: parent
    visible: !root.pictured
    asynchronous: true
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true
    // Drawn by size on screen: these are SVG.
    sourceSize: Qt.size(root.pixels, root.pixels)
    // Not drawn at all behind a picture.
    source: root.dock && root.entry && !root.pictured ? root.dock.fileIcon(root.entry.path, root.entry.isDir, root.entry.suffix) : ""
  }

  Image {
    id: flat
    visible: root.piled && root.pictured
    width: root.shownWidth
    height: root.shownHeight
    x: Math.round((root.width - width) / 2)
    y: root.height - height
    asynchronous: true
    smooth: true
    mipmap: true
    fillMode: Image.PreserveAspectFit
    sourceSize: Qt.size(root.pixels, root.pixels)
    source: root.piled ? root.picture : ""

    Rectangle {
      anchors.fill: parent
      color: "transparent"
      border.width: 1
      border.color: Util.alpha(Commons.Color.popups.text, 0.3)
    }
  }

  Loader {
    id: rounded
    active: !root.piled && root.picture !== ""
    visible: root.pictured
    width: root.shownWidth
    height: root.shownHeight
    x: Math.round((root.width - width) / 2)
    y: Math.round((root.height - height) / 2)

    sourceComponent: ClippingRectangle {
      property alias image: picture

      radius: Math.max(2, Math.round(root.width * 0.07))
      color: "transparent"
      border.width: 1
      border.color: Util.alpha(Commons.Color.popups.text, 0.3)
      contentUnderBorder: true

      Image {
        id: picture
        anchors.fill: parent
        asynchronous: true
        smooth: true
        mipmap: true
        source: root.picture
      }

      Rectangle {
        visible: !!root.entry && FolderModel.kindOf(root.entry.suffix) === "video"
        anchors.centerIn: parent
        width: Math.round(Math.min(parent.width, parent.height) * 0.5)
        height: width
        radius: width / 2
        color: Qt.rgba(0, 0, 0, 0.55)

        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "󰐊"
          color: "white"
          font.family: Style.font.family
          font.pixelSize: Math.max(6, Math.round(parent.width * 0.7))
        }
      }
    }
  }
}
