# Tazmany Web App

Marketplace peruano de ofertas y cupones digitales. GitHub Pages publica la interfaz en tazmany.com. Supabase gestiona autenticación, PostgreSQL, documentos privados y funciones de pago de prueba.

## Estado al 20 de diciembre de 2026

- **Ubicaciones y catálogo**. Perú activo con 1.893 distritos, 13 países en próxima apertura y 68 ofertas con 10 % de descuento sobre la tarifa base. [Flujos, procedencia y tarifario](docs/arquitectura/UBICACIONES_Y_CATALOGO_PE.md).
- **S11**. Suscripciones, contratos y sesiones en Supabase. [Publicación y operaciones](docs/arquitectura/S11_PUBLICACION_Y_OPERACIONES.md).
- **S10**. Pagos, canjes y liquidaciones solo en sandbox. [Alcance de las pruebas](docs/arquitectura/S10_CORTE_Y_LIQUIDACIONES_SANDBOX.md). Los cobros reales y Club siguen desactivados.

## Desarrollo y publicación

Usa Node.js 20 o posterior y ejecuta `npm run verify`. Las fuentes activas son `index.html`, su copia de retorno OAuth `supabase-preview.html`, `supabase-preview-adapter.js` y los recursos de `assets/`. La construcción genera `dist/preview` y `dist/github` sin sobrescribir la raíz. Los scripts en `src/` y `worker/` corresponden a la arquitectura anterior.

## Historial anterior a la migración a Supabase

Las instrucciones siguientes son históricas y no se deben usar para publicar la web actual.

### Fase 4.0 — órdenes y reservas sin cobro

- Todos los importes se almacenan como céntimos enteros y se presentan correctamente: `8990` equivale a `S/ 89.90`.
- Las tarjetas priorizan el precio Club con 3 % de cashback; el precio público muestra 1 %.
- El banner de Club Tazmany comunica S/ 4.90 el primer mes y S/ 9.90 desde el segundo.
- Se añadió favicon con el isotipo oficial y viewport responsive para móviles, tablets y escritorio.
- El catálogo público se conserva temporalmente en caché del navegador y el panel del cliente se precarga y cachea durante 60 segundos.
- El backend crea órdenes idempotentes, congela precio y condiciones, y reserva inventario durante 10 minutos.
- La cancelación o expiración libera la reserva. El servidor decide si corresponde precio público o Club.
- `setupTazmanyPhase4()` aplica las columnas incrementales y `getTazmanyPhase4Diagnostics()` verifica el inicio de la fase.
- Mercado Pago, confirmación de pagos, cupones y cobro del Club siguen desactivados.

### Ajuste visual final — 0.3.15

- Las operaciones de acceso y perfil muestran un modal de carga con el nombre de la tarea y un indicador circular animado.
- Los mensajes amarillos dejan de usarse como indicador de espera; permanecen disponibles para confirmaciones y los errores continúan visibles en el formulario.
- El selector de WhatsApp muestra de forma compacta la bandera y el código internacional; Perú (`+51`) continúa predeterminado.
- Club Tazmany queda configurado a S/ 4.90 el primer mes y S/ 9.90 al mes desde el segundo.
- `setupTazmanyPhase315()` actualiza el plan existente y `getTazmanyPhase315Diagnostics()` verifica precios, beneficios y que los cobros sigan desactivados.

### Cierre de Fase 3 — 0.3.14

- Google propone nombres y apellidos en el perfil cuando la cuenta los entrega, sin reemplazar información previamente guardada.
- El documento sigue siendo solicitado porque Google no entrega DNI, carné de extranjería ni pasaporte.
- El campo de contacto se presenta como WhatsApp y separa país/código internacional del número.
- Perú (`+51`) queda predeterminado y el selector incluye más de 240 países y territorios.
- El teléfono se normaliza en formato E.164 y el país elegido se conserva en datos privados.
- `setupTazmanyPhase314()` aplica la columna final y `getTazmanyPhase314Diagnostics()` confirma el cierre de la fase.

### Hotfix del relay 0.3.13

- Cloudflare envía los POST a la raíz `/exec` de Apps Script; no usa `/exec/api`, que Google puede interceptar con un error 401.
- La URL de la implementación activa se conserva exactamente como fue copiada desde Apps Script.
- El navegador continúa consumiendo el endpoint público `/api` del Worker; este cambio solo afecta la conexión interna Worker → Apps Script.

### Portal conectado 0.3.12

- `tazmany.com` es el dominio canónico del portal, las páginas legales y los activos públicos.
- El archivo `CNAME` preserva la configuración de GitHub Pages al actualizar el repositorio.
- Apps Script y el relay aceptan `tazmany.com`, `www.tazmany.com` y temporalmente la URL técnica de GitHub.
- Google Identity continúa en staging y usa solamente `openid`, `email` y `profile`.

### Cierre legal 0.3.10

- `privacidad.html` informa el uso de datos de cuenta, Google Identity, proveedores tecnológicos y derechos ARCO.
- `terminos.html` establece las reglas generales de cuentas, ofertas, cupones, cancelaciones y reclamos.
- El portal enlaza ambos documentos y utiliza `tazmani.store@gmail.com` como contacto público provisional.
- Las versiones de aceptación vigentes son `2026-08-27`.

### Cierre prepagos 0.3.9

- Se retiraron del portal los avisos de demo, desarrollo, fases y arquitectura interna.
- Se eliminó temporalmente el bloque público “Haz que más personas descubran tu negocio”.
- El acceso directo a Comercio dejó de mostrarse en la navegación móvil pública; el módulo permanece disponible para cuentas autorizadas.
- Una web sin conexión al servicio ya no simula una suscripción ni guarda una confirmación falsa en el navegador.
- `getTazmanyPhase39Diagnostics()` verifica limpieza pública, bloqueos de cobro y preparación técnica antes de la Fase 4.
- Las nuevas pruebas impiden reintroducir accidentalmente esos mensajes internos.

### Actualización visual 0.3.8

- Se reemplazó el activo oficial `assets/brand/tazmany-logo.png` por el último logo aprobado, sin recortarlo, recolorearlo, deformarlo ni redibujarlo.
- El encabezado y el pie usan el mismo archivo oficial tanto en GitHub Pages como en la Web App de Apps Script.
- La URL del logo incorpora `?v=0.3.8` para evitar que el navegador muestre la imagen anterior desde caché.
- No hay migraciones de Google Sheets ni nuevas funciones de setup para esta actualización visual.

### Corrección 0.3.7

- La Web App directa reconoce `google.script.run` y ya no se confunde con GitHub Pages sin relay.
- El formulario de suscripción solo confirma el alta después de persistir el correo en `MARKETING_SUBSCRIBERS`.
- `FrontendBridgeSetup.gs` vuelve a incluirse en la entrega incremental para proyectos que omitieron el paquete 0.3.5.
- `getTazmanyPrePaymentReadinessDiagnostics()` concentra identidad, RBAC, comercios, suscriptores y puente antes de habilitar pagos.

### Qué incorpora la Fase 3.6

- El visitante elige Perú y su ciudad sin registrarse; la preferencia se guarda en `localStorage`.
- La geolocalización solo se solicita al pulsar “Sugerir con mi ubicación” y requiere confirmación.
- Un correo suscrito se guarda en `MARKETING_SUBSCRIBERS`, nunca se convierte automáticamente en `USERS`.
- `CAMPAIGNS` y `CAMPAIGN_OPTIONS` distinguen `offer_price_cents` y `club_price_cents`.
- Club Tazmany queda configurado a S/ 4.90 el primer mes y S/ 9.90 después, con estado `COMING_SOON` y sin cobros.
- La UI conserva la paleta Tazmany y usa iconos SVG originales; no contiene recursos ni interfaz copiada de Groupon.

Después de `clasp push`, ejecuta `getTazmanyPhase36Diagnostics()`, `getTazmanyFrontendBridgeDiagnostics()` y `getTazmanyPrePaymentReadinessDiagnostics()`.

### Real en la Web App de Apps Script

- Portal público y dashboards responsive con la identidad “Ahorro amarillo + ámbar + navy”.
- Inicio de sesión por código OTP enviado con `MailApp`.
- Sesiones propias: el navegador recibe el token una sola vez y Sheets guarda solo su hash.
- Perfil de cliente, ciudades, consentimiento de marketing separado y aceptaciones legales versionadas.
- RBAC verificado en backend para los paneles de cliente y comercio.
- Idempotencia para solicitudes OTP, verificación y guardado de perfil.
- Google Identity Services en desarrollo/staging cuando se configura el Client ID.
- Expediente de comercio con estados, RUC validado, sucursales, cuenta enmascarada y datos sensibles hasheados.
- Contrato marco PDF versionado en Drive con hash y evidencia de aceptación operativa.
- Creación de campañas, opciones, stock, vigencias, sedes y versiones inmutables.
- Moderación con permisos separados para comercios y campañas, motivos y auditoría.
- Logotipo oficial transparente de Tazmany e iconografía SVG propia para categorías.
- Gateway de acciones con lista permitida, validación de origen y secreto compartido entre relay y Apps Script.
- Cliente web capaz de usar `google.script.run` dentro de Apps Script o la API remota cuando GitHub Pages tiene configurado el relay.

### Visual o pendiente

- El build de GitHub exige `TAZMANY_API_BASE_URL`; `tazmany.com` no debe publicarse como una vista desconectada.
- Órdenes y reservas temporales de inventario son reales en backend desde 0.4.0; los pagos, cupones, cashback acreditado y liquidaciones siguen pendientes.

### Pendiente o bloqueado

- La verificación de Google mediante `tokeninfo` está permitida solo en desarrollo/staging. Producción exige configurar un relay que valide criptográficamente el ID token con una biblioteca oficial de Google.
- El celular se registra, pero queda `phoneVerified: false` hasta integrar un proveedor SMS.
- Mercado Pago, confirmación de compras, QR, canjes y operaciones financieras permanecen desactivados. Las reservas creadas en 0.4.0 no procesan dinero.
- El relay debe desplegarse y superar las pruebas de OTP, sesiones, RBAC e idempotencia antes de iniciar la Fase 4.

## Arquitectura

```text
GitHub (fuente oficial)
  ├─ GitHub Pages → index.html público
  │                  └─ HTTPS → relay con CORS/origen/secreto
  │                               └─ POST /exec/api
  └─ clasp → src/ → proyecto Apps Script independiente
                    ├─ HtmlService
                    ├─ google.script.run
                    ├─ gateway de API para el relay
                    ├─ servicios + RBAC + idempotencia
                    ├─ Google Sheets
                    └─ Google Drive / MailApp
```

El navegador nunca lee ni escribe Sheets directamente. Cada ambiente debe tener su propio proyecto Apps Script, Spreadsheet, carpeta Drive y deployment ID.

## Estructura principal

```text
├── .github/workflows/
│   ├── ci.yml
│   └── deploy.yml
├── index.html            vista visual para GitHub Pages
├── assets/brand/
├── docs/
├── src/
│   ├── *Service.gs
│   ├── Setup.gs
│   ├── Phase2Setup.gs
│   ├── Phase3Setup.gs
│   ├── FrontendApiGateway.gs
│   ├── FrontendBridgeSetup.gs
│   ├── MerchantOnboardingService.gs
│   ├── CampaignWorkflowService.gs
│   ├── ContractService.gs
│   ├── ModerationService.gs
│   ├── appsscript.json
│   ├── index.html
│   ├── auth.html
│   ├── category-icons.html
│   ├── phase3.html
│   ├── styles.html
│   └── scripts.html
├── tests/unit/
├── tools/
├── worker/tazmany-api-relay.js
├── wrangler.toml
└── dist/                  generado; no versionado
```

## Vista visual en GitHub Pages

1. Sube `index.html` a la raíz del repositorio, al mismo nivel que `README.md`.
2. Abre **Settings → Pages**.
3. En **Build and deployment → Source**, elige **Deploy from a branch**.
4. Selecciona la rama **main** y la carpeta **/(root)**; luego pulsa **Save**.
5. Espera la publicación y abre la URL mostrada por GitHub Pages.

El `index.html` raíz contiene los parciales compilados, el relay HTTPS y los activos de marca. El build público falla si no recibe `TAZMANY_API_BASE_URL`, por lo que no puede publicarse accidentalmente como una vista desconectada. Apps Script no sirve otra copia visual: su `doGet()` redirige a `https://tazmany.com` y `doPost()` conserva el API privado consumido por el relay.

Si el repositorio todavía contiene `.github/workflows/pages.yml`, elimínalo una sola vez al cambiar a **Deploy from a branch**. Los workflows `ci.yml` y `deploy.yml` se conservan.

## Entregas incrementales a GitHub

A partir de `0.2.1`, cada avance manual se entrega como actualización incremental:

- el ZIP incluye solamente archivos nuevos o modificados;
- cada archivo conserva su ruta exacta dentro del repositorio;
- los assets sin cambios no se repiten;
- las eliminaciones se indican expresamente en la entrega;
- un paquete completo se genera solo al solicitarlo o al cerrar un hito.

Cuando cambie la interfaz, el `index.html` raíz se incluirá entre los modificados para que GitHub Pages muestre la versión más reciente.

## Subir todos los archivos a Apps Script desde macOS

Requisitos: Node.js 20 o superior, Git y una cuenta Google.

```bash
cd ~/Downloads/tazmany-webapp
node -v
npm install
npm install --global @google/clasp
clasp login
```

Activa **Google Apps Script API** en <https://script.google.com/home/usersettings>. Luego crea un proyecto independiente en <https://script.google.com/>, copia su **Script ID** y ejecuta:

```bash
cp .clasp.example.json .clasp.json
nano .clasp.json
```

Contenido local de `.clasp.json`:

```json
{
  "scriptId": "PEGA_AQUI_EL_SCRIPT_ID",
  "rootDir": "src"
}
```

Guarda en `nano` con `Control + O`, `Enter` y sal con `Control + X`. Después:

```bash
npm run verify
clasp status
clasp push
clasp open-script
```

`.clasp.json` y `.clasprc.json` están ignorados por Git y no deben subirse.

## Funciones que debes ejecutar

En el editor de Apps Script, ejecuta en este orden y acepta los permisos solicitados:

1. `setupTazmany()` — crea o actualiza el Spreadsheet, las 60 hojas, Drive, migraciones y datos demo.
2. `setupTazmanyPhase2()` — confirma las hojas de autenticación y genera el pepper secreto y valores seguros por defecto. Es idempotente.
3. `installTazmanyAuthTriggers()` — instala una limpieza lógica diaria de sesiones, OTP e idempotencias vencidas.
4. `setupTazmanyPhase3()` — aplica las estructuras de comercios, documentos, campañas, contratos y carpetas privadas.
5. `getTazmanyPhase2Diagnostics()` — comprueba configuración, modo de Google y cuota restante de correo.
6. `getTazmanyPhase3Diagnostics()` — resume comercios, campañas, contratos y problemas pendientes.
7. `setupTazmanyFrontendBridge()` — registra el origen inicial de GitHub Pages y verifica la configuración del puente.
8. `getTazmanyFrontendBridgeDiagnostics()` — comprueba que el secreto y los orígenes estén configurados sin revelar el secreto.
9. `getTazmanyPrePaymentReadinessDiagnostics()` — bloquea el paso a pagos mientras Google Identity o el puente seguro tengan problemas.

`seedDemoData()` ya es llamado por `setupTazmany()`. Solo ejecútalo aparte si deseas reponer datos ficticios determinísticos.

## Propiedades de la secuencia de comandos

En **Configuración del proyecto → Propiedades de la secuencia de comandos**:

| Propiedad | Valor de desarrollo | Secreto |
| --- | --- | --- |
| `TAZMANY_ENVIRONMENT` | `development` | No |
| `TAZMANY_LOGO_URL` | URL HTTPS del logo oficial; opcional si se conserva el valor público inicial | No |
| `TAZMANY_GOOGLE_CLIENT_ID` | Client ID web de Google | No |
| `TAZMANY_GOOGLE_VERIFY_MODE` | `TOKENINFO` solo en dev/staging | No |
| `TAZMANY_GOOGLE_VERIFY_URL` | URL HTTPS del relay para producción | No |
| `TAZMANY_GOOGLE_VERIFY_RELAY_SECRET` | secreto compartido del relay | Sí |
| `TAZMANY_API_RELAY_SECRET` | secreto aleatorio de 64 caracteres compartido exclusivamente con el Worker | Sí |
| `TAZMANY_ALLOWED_FRONTEND_ORIGINS` | `https://tazmany.com,https://www.tazmany.com,https://jeffersonmgr07.github.io` durante la transición | No |
| `TAZMANY_AUTH_PEPPER` | generado por setup | Sí |
| `TAZMANY_SESSION_TTL_HOURS` | `168` | No |
| `TAZMANY_OTP_TTL_MINUTES` | `10` | No |
| `TAZMANY_OTP_MAX_ATTEMPTS` | `5` | No |
| `TAZMANY_TERMS_VERSION` | `2026-08-27` | No |
| `TAZMANY_PRIVACY_VERSION` | `2026-08-27` | No |

Los IDs de Spreadsheet y Drive son creados automáticamente. Nunca copies el pepper ni el secreto del relay al repositorio.

## Configurar Google Identity Services

1. En Google Cloud crea/configura la pantalla de consentimiento OAuth.
2. Crea una credencial **OAuth client ID → Web application**.
3. Añade `https://tazmany.com` y `https://www.tazmany.com` como orígenes HTTPS. Conserva `https://jeffersonmgr07.github.io` únicamente como respaldo técnico durante la transición.
4. Copia el Client ID en `TAZMANY_GOOGLE_CLIENT_ID`.
5. Mantén `TAZMANY_GOOGLE_VERIFY_MODE=TOKENINFO` únicamente en development/staging.

La identidad persistente usa el claim `sub`, no el correo. El backend valida audiencia, emisor, expiración, correo verificado y nonce. Cuentas Google con correo externo a Gmail/Workspace deben completar OTP adicional.

## Desplegar la Web App

Primera publicación:

1. En Apps Script abre **Implementar → Nueva implementación → Aplicación web**.
2. Ejecutar como: **propietario del proyecto**.
3. Para desarrollo, habilita solo las personas de prueba necesarias. Abre acceso general cuando el checklist de producción esté aprobado.
4. Prueba `.../exec?view=home`, inicia sesión y luego abre cliente/comercio desde el menú.

Actualizaciones posteriores:

```bash
clasp push
clasp version "Tazmany Fase 3.6 v0.3.6"
clasp deployments
clasp redeploy DEPLOYMENT_ID VERSION_NUMBER "Tazmany Fase 3.6 v0.3.6"
```

La guía ampliada está en [`docs/despliegue/GUIA_MACOS_CLASP_APPS_SCRIPT.md`](docs/despliegue/GUIA_MACOS_CLASP_APPS_SCRIPT.md).

## Idempotencia

Idempotencia significa que repetir la misma solicitud no duplica el efecto. Tazmany guarda un hash de una llave única y del contenido solicitado:

- dos clics para pedir OTP producen un solo desafío;
- repetir una verificación no crea varias sesiones;
- reenviar el guardado de perfil no duplica aceptaciones;
- repetir el alta del comercio, guardado de campaña, contrato o decisión de moderación no duplica el efecto;
- en fases futuras, un webhook repetido no podrá crear dos pagos o dos cupones.

Si la misma llave llega con datos diferentes, el backend la rechaza como conflicto.

## Verificación local

```bash
npm run lint
npm test
npm run build:preview
npm run verify
```

Abre `index.html` para revisar la interfaz conectada de GitHub Pages. Para reconstruirla utiliza `TAZMANY_API_BASE_URL="https://TU-WORKER.workers.dev" npm run build:github`; el comando se detiene si falta el relay. `npm run verify` genera solo el preview de `dist/` y no reemplaza el index público conectado.

## Seguridad relevante

- Solo se almacenan hashes de sesión, OTP, documento e idempotencia.
- Las hojas privadas y de auditoría reciben protección de advertencia y deben tener acceso humano mínimo.
- OTP vence en 10 minutos, permite 5 intentos y aplica límites temporales.
- RBAC se decide en backend; ocultar un botón nunca reemplaza la autorización.
- Las fechas se guardan en UTC y se muestran en `America/Lima`.
- Mercado Pago sigue fuera del código de esta fase. Se habilitará en la Fase 4 después de probar identidad, permisos e idempotencia en el ambiente de desarrollo.

## Progreso de fases

- Completadas: Fases 0, 1, 2 y 3; además, incremento técnico 3.5 para publicación desde GitHub Pages.
- Siguiente: Fase 4 — Mercado Pago, órdenes, confirmación independiente y cupones.
- Restantes después de esta entrega: 6 fases, de la 4 a la 9.

## Usuarios y operaciones demo

`setupTazmany()` llama automáticamente a `seedDemoData()` y crea nueve registros ficticios en `USERS`:

- 1 superadministrador, 1 administrador, 1 finanzas, 1 soporte y 1 moderador;
- 2 clientes;
- 2 propietarios de comercio.

También crea seis comercios, campañas en diferentes estados, cuatro órdenes, cuatro pagos y cuatro cupones de demostración. Los correos `@demo.tazmany.pe` son registros de interfaz y no reciben OTP. Para probar un acceso real utiliza un correo propio: el primer OTP o ingreso Google crea una cuenta cliente real; los roles administrativos o comerciales deben asignarse de forma controlada en desarrollo.
