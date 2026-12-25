#!/bin/sh
# usage: make-remote.sh <repository> <work folder> <screenshot folder URL> [update]
# Builds a small unsigned Flatpak repository out of nothing, for the tests: a runtime, apps and an add-on. With
# "update", publishes a newer version of the editor and of the runtime.
set -eu
repo=$1
server=$3
work=$2/build-${4:-first}
version=1.0
[ "${4:-}" = update ] && version=2.0
arch=$(flatpak --default-arch)
runtime=com.example.Platform

export_ref () { # folder, extra flags...
    folder=$1; shift
    flatpak build-export --disable-sandbox --no-update-summary --arch="$arch" "$@" "$repo" "$folder" stable >/dev/null
}

make_runtime () {
    dir=$work/runtime
    mkdir -p "$dir/usr/share" "$dir/files"
    printf '[Runtime]\nname=%s\nruntime=%s/%s/stable\n' $runtime $runtime "$arch" > "$dir/metadata"
    echo "$version" > "$dir/usr/share/version"
    export_ref "$dir" --runtime --files=usr
}

appstream () { # folder, id
    mkdir -p "$1/files/share/app-info/xmls" "$1/files/share/app-info/icons/flatpak/64x64" \
        "$1/files/share/applications" "$1/export/share/applications"
    cat > "$1/component.xml"
    { echo '<?xml version="1.0" encoding="UTF-8"?><components version="0.16">'; cat "$1/component.xml"; echo '</components>'; } \
        | gzip -n > "$1/files/share/app-info/xmls/$2.xml.gz"
}

app () { # id, permissions, category
    dir=$work/$1
    appstream "$dir" "$1"
    printf '[Application]\nname=%s\nruntime=%s/%s/stable\nsdk=%s/%s/stable\ncommand=true\n\n%b' \
        "$1" $runtime "$arch" $runtime "$arch" "$2" > "$dir/metadata"
    printf '[Desktop Entry]\nType=Application\nName=%s\nExec=true\nCategories=%s;\n' "$1" "$3" \
        > "$dir/export/share/applications/$1.desktop"
    cp "$dir/export/share/applications/$1.desktop" "$dir/files/share/applications/"
    export_ref "$dir" --files=files
}

make_runtime

app com.example.Editor '[Context]\nshared=network;ipc;\nsockets=x11;session-bus;system-bus;\ndevices=all;\nfilesystems=home;host:ro;xdg-download;~/.config/autostart;/opt/data;\n\n[Session Bus Policy]\nca.desrt.dconf=talk\norg.freedesktop.Flatpak=talk\norg.freedesktop.Notifications=talk\n\n[System Bus Policy]\norg.freedesktop.GeoClue2=talk\n' Utility <<END
<component type="desktop-application">
  <id>com.example.Editor</id>
  <name>Example Editor</name>
  <summary>Write things down</summary>
  <developer id="com.example"><name>Example Studio</name></developer>
  <project_license>GPL-3.0-or-later</project_license>
  <description><p>An editor   for   writing.</p><ul><li>Fast</li></ul></description>
  <categories><category>Utility</category><category>TextEditor</category></categories>
  <launchable type="desktop-id">com.example.Editor.desktop</launchable>
  <url type="homepage">https://example.com</url>
  <url type="bugtracker">https://example.com/bugs</url>
  <url type="help">https://example.com/help</url>
  <url type="translate">https://example.com/translate</url>
  <url type="donation">https://example.com/donate</url>
  <url type="contact">mailto:hello@example.com</url>
  <branding><color type="primary" scheme_preference="light">#3689e6</color></branding>
  <content_rating type="oars-1.1">
    <content_attribute id="social-chat">intense</content_attribute>
    <content_attribute id="social-location">mild</content_attribute>
    <content_attribute id="social-info">moderate</content_attribute>
    <content_attribute id="money-purchasing">intense</content_attribute>
  </content_rating>
  <screenshots>
    <screenshot type="default"><caption>Writing</caption><image type="source" width="800" height="600">$server/one.png</image></screenshot>
    <screenshot><image type="source" width="1600" height="900">$server/two.png</image></screenshot>
  </screenshots>
  <releases>
    <release version="$version" timestamp="$([ $version = 2.0 ] && echo 1760000000 || echo 1700000000)"><description><p>Version $version</p></description></release>
    <release version="0.9" timestamp="1600000000"/>
  </releases>
  <bundle type="flatpak">app/com.example.Editor/$arch/stable</bundle>
</component>
END

if [ "${4:-}" != update ]; then
app com.example.Game '[Context]\nfilesystems=home:ro;xdg-download:ro;\n' Game <<END
<component type="desktop-application">
  <id>com.example.Game</id>
  <name>Example Game</name>
  <summary>Shoot the shapes</summary>
  <developer id="com.example"><name>Example Studio</name></developer>
  <categories><category>Game</category><category>ActionGame</category></categories>
  <launchable type="desktop-id">com.example.Game.desktop</launchable>
  <custom><value key="com.oculusdesktop.bypasses-parental-controls">true</value></custom>
  <supports><control>gamepad</control></supports>
  <content_rating type="oars-1.1">
    <content_attribute id="violence-fantasy">intense</content_attribute>
    <content_attribute id="violence-bloodshed">moderate</content_attribute>
    <content_attribute id="drugs-narcotics">mild</content_attribute>
    <content_attribute id="sex-themes">mild</content_attribute>
    <content_attribute id="language-profanity">moderate</content_attribute>
    <content_attribute id="money-gambling">mild</content_attribute>
    <content_attribute id="social-chat">mild</content_attribute>
  </content_rating>
  <releases><release version="3.1" timestamp="1750000000"/></releases>
  <bundle type="flatpak">app/com.example.Game/$arch/stable</bundle>
</component>
END

app com.example.Paint '[Context]\nshared=network;\n' Graphics <<END
<component type="desktop-application">
  <id>com.example.Paint</id>
  <name>Example Paint</name>
  <summary>Draw things</summary>
  <developer id="org.other"><name>Other People</name></developer>
  <categories><category>Graphics</category><category>2DGraphics</category></categories>
  <launchable type="desktop-id">com.example.Paint.desktop</launchable>
  <screenshots><screenshot><image type="source" width="800" height="600">$server/missing.png</image></screenshot></screenshots>
  <custom><value key="com.oculusdesktop.services">{"services": [{"name": "brushes", "activation": ["dbus"], "network": false, "system": false}]}</value></custom>
  <releases><release version="5" timestamp="1740000000"><description><p>Brushes</p></description></release></releases>
  <bundle type="flatpak">app/com.example.Paint/$arch/stable</bundle>
</component>
END

addon=$work/addon
appstream "$addon" com.example.Editor.Spelling <<END
<component type="addon">
  <id>com.example.Editor.Spelling</id>
  <extends>com.example.Editor</extends>
  <name>Spelling</name>
  <summary>Checks spelling</summary>
  <bundle type="flatpak">runtime/com.example.Editor.Spelling/$arch/stable</bundle>
</component>
END
printf '[Runtime]\nname=com.example.Editor.Spelling\n\n[ExtensionOf]\nref=app/com.example.Editor/%s/stable\n' "$arch" > "$addon/metadata"
export_ref "$addon" --runtime --files=files
fi

flatpak build-update-repo "$repo" >/dev/null
