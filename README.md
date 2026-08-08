# FlowRecorder

Native macOS app to record display, window, or region, with microphone and system audio, plus a ScreenFlow-style editor (trim/split, zoom, callouts, cursor effects, export).  
Studio-style UI. **English by default**; switch to **Español** in Preferences.

**Requisitos:** macOS 14+, Xcode 15+, cuenta Apple Development.

---

## Permisos (primera vez)

FlowRecorder necesita dos permisos del sistema. Sin ellos no puede capturar.

### 1. Grabación de pantalla

1. Abre FlowRecorder.
2. En el modal de permisos, pulsa **Activar** / ve a Ajustes.
3. **Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla**.
4. Activa **FlowRecorder** (toggle azul).
5. **Cierra la app por completo** y vuelve a abrirla  
   (en Xcode: Stop ⏹ y luego Run ⌘R).

> macOS solo aplica este permiso en el **siguiente** lanzamiento del proceso.

### 2. Micrófono

1. Al iniciar una grabación con micrófono, macOS pedirá acceso, o
2. **Ajustes del Sistema → Privacidad y seguridad → Micrófono** → activa FlowRecorder.

### Firma importante

Copy `Config/Local.xcconfig.example` → `Config/Local.xcconfig` and set your `DEVELOPMENT_TEAM`.  
That file is gitignored. Do not use “Sign to Run Locally”: ad-hoc signing makes macOS treat each build as a different app, so Screen Recording permission does not persist.

---

## Cómo usar

### Grabar

1. Elige fuente: **pantalla**, **ventana/app** o **región**.
2. Ajusta micrófono / audio del sistema.
3. (Opcional) Preferencias: carpeta de salida, cuenta atrás, resolución, FPS.
4. **Iniciar grabación** → countdown → HUD flotante.
5. Atajos: `⌃⌘R` iniciar/detener · `⌃⌘P` pausa · `Esc` cancela countdown.
6. Los archivos van a `~/Movies/FlowRecorder` (o la carpeta que elijas).
7. Biblioteca en la sidebar **Grabaciones**.

### Editar

1. Tras grabar, pulsa **Editar**, o usa **Editar** en la biblioteca.
2. Timeline: **Split** (`⌘B`), **Cut**, trim del clip, arrastrar clips.
3. **Add Zoom** para keyframes de zoom/pan; ajusta escala y ancla en el inspector.
4. Herramientas de anotación (texto / flecha / resaltado): selecciónalas y toca el preview, o **Add Callout**.
5. Efectos de cursor (highlight + ripple) si la grabación tiene log de cursor (`.cursor.jsonl`).
6. Volúmenes de audio sistema / micrófono en el inspector.
7. **Export** genera un `.mov` / `.mp4` editado; los proyectos se guardan en `Movies/FlowRecorder/Projects/*.flowproj`.

---

## Desarrollo

```bash
open FlowRecorder.xcodeproj
```

Crea `Config/Local.xcconfig` con tu Team ID (ver ejemplo) y corre con `⌘R`.

Por terminal:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -scheme FlowRecorder -configuration Debug -destination 'platform=macOS' build
```

### Release local (archivo .app)

```bash
./scripts/export-release.sh
# → dist/FlowRecorder.app
```

---

## Distribución (opcional)

Para compartir fuera de tu Mac (Developer ID + notarización):

1. En Apple Developer: certificado **Developer ID Application**.
2. En Xcode: Product → Archive → Distribute App → Developer ID.
3. Activa notarización automática (o `notarytool`).
4. Engrapa el ticket: `xcrun stapler staple FlowRecorder.app`.

Sin notarizar, en otros Macs puede aparecer el aviso de Gatekeeper (“no se puede abrir porque no se puede verificar el desarrollador”). Para uso personal en tu máquina, **Apple Development + Release** basta.

---

## Estructura

```
FlowRecorder/
  Models/          AppPhase, fuentes, secciones
  Services/        captura, permisos, HUD, preferencias, biblioteca
  ViewModels/      AppSessionModel
  Views/           Studio, permisos, HUD, countdown
  Editor/          proyecto, timeline, zoom, callouts, cursor, export
  Theme/           AppTheme
```

---

## Versión

- Marketing: **1.1**
- Build: **1**
