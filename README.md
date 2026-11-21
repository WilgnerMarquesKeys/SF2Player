# Céu na Terra

Mixer de SoundFonts (.sf2) multicamadas para macOS (Swift + AppKit), compatível com macOS 10.15+ (Intel e Apple Silicon).

- 8 camadas, cada uma com seu .sf2, volume, pan, reverb próprio, mute, solo, faixa de teclas, canal MIDI e transposição
- MIDI Learn: mapeie faders e knobs de qualquer controlador MIDI (USB ou Bluetooth)
- Pad em 4 registros (grave, médio-grave, médio e agudo)
- 4 memórias de performance
- Teclado virtual, Panic e master com ganho de até +9 dB

## Compilar na nuvem
Faça push para o GitHub. O workflow `.github/workflows/build-macos.yml` gera `CeuNaTerra-macOS.zip`
(em *Actions → Artifacts* e, para tags `v*`, em *Releases*).

## Primeira abertura no Mac
O app é assinado de forma ad-hoc. Se o macOS bloquear: botão direito no app → **Abrir**,
ou rode `xattr -cr "Céu na Terra.app"` no Terminal.
