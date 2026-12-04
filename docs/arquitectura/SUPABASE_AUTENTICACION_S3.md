# S3 — Autenticación y perfiles en Supabase

Prueba aislada: `supabase-preview.html`. El index público conserva Apps Script y no se habilitan compras. El SDK 2.120.0 usa solo clave publicable. Las cuatro migraciones aplicadas están registradas en supabase/migrations.

## Ajustes requeridos del propietario
- Authentication > URL Configuration: autorizar https://tazmany.com/supabase-preview.html y las variantes exactas ?view=merchant, ?view=customer y ?view=admin.
- Authentication > Sign In / Providers > Google: configurar Client ID y Client Secret de Google Cloud; redirect autorizado en Google: https://uwxaqhvnqhiaaeujkgqm.supabase.co/auth/v1/callback. No copiar secretos a GitHub ni al chat.
- Mantener verificación de correo activa. SMTP predeterminado limitado a miembros autorizados del equipo. Configurar SMTP propio antes de abrir al público. El preview acepta Magic Link o código si la plantilla incluye {{ .Token }}.
- Tras iniciar sesión, confirmar la cuenta verificada que recibirá el rol SUPERADMIN. No se concede automáticamente al primer registro.

## Verificación
33 tablas privadas con RLS, cinco ciudades con coordenadas, cinco categorías, cinco distritos de Lima. Pruebas SQL con dos usuarios temporales (revertidas): perfil, ciudades, acceso administrativo denegado, propiedad del comercio, sesión cruzada rechazada. Asesor de seguridad sin advertencias en la última revisión. El catálogo solo expone información pública y los perfiles requieren sesión y email confirmado.

## Límites
Borrador comercial básico, sin verificación documental, contrato ni sucursales habilitadas. Perfil comprador básico, sin validación documental. Roles administrativos preparados; no hay administrador asignado todavía. Los dashboards en preview son iniciales y no se deben interpretar como datos financieros completos. No se han importado datos reales ni realizado pruebas de navegador o entrega de correo; falta completar Google/SMTP/redirects. El proyecto Pacha Eats y la web principal permanecen intactos.
