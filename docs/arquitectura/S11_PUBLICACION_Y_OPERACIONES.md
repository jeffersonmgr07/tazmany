# S11 · Publicación y operaciones Supabase

Solo sandbox. No activa cobros ni importa datos de Sheets. El HTML raíz y el retorno OAuth
supabase-preview.html deben coincidir. El adaptador se carga con la versión s11-operations.

## Orden de instalación

1. Confirmar en Supabase que el proyecto de pruebas corresponde al origen configurado y tiene
   aplicadas las migraciones hasta 20261205015846. Verificar una copia de respaldo.
2. En Tazmany Project ya está registrada la versión 20261220235904. En un entorno nuevo aplicar una sola vez supabase/migrations/20261220235904_s11_operations.sql antes de publicar.
   Ejecutar supabase/tests/s11.sql en el entorno de prueba. Verifica privilegios y consentimiento
   con transacción revertida. Detener la publicación si falla alguna comprobación.
3. Con Node 20 o superior ejecutar npm run verify. El sitio se valida y copia desde la raíz
   a dist/preview y dist/github. Ambas carpetas son regenerables y se limpian en cada build.
   No publicar el directorio dist completo ni el antiguo dist/index.html.
   Si Pages sirve la raíz de main, la integración de la rama actualiza los HTML y el adaptador.
   Si el despliegue usa artefactos, apuntar exclusivamente a dist/github.
4. Probar el retorno OAuth y los accesos /negocios/ y /admin/. Con dos dispositivos de una misma
   cuenta de prueba, cerrar solo el segundo y comprobar que no se renueva. Las sesiones se consultan
   en auth.sessions y se elimina únicamente la fila propia seleccionada. Verificar compatibilidad del
   esquema gestionado y permisos del propietario de la función antes de publicar. Los JWT emitidos
   pueden seguir vigentes hasta caducar en servicios que no consultan tazmany.require_user().
5. Con comercio aprobado y rol MERCHANT_OWNER, generar dos veces, comparar ID y huella, imprimir
   y aceptar solo el contrato de prueba. Comprobar que el registro persiste al recargar.
   El texto emitido y su aceptación se conservan en tablas privadas. El navegador permite guardar
   el PDF. La huella corresponde al texto UTF-8, no al archivo impreso. No equivale a firma digital.
6. Comprobar suscripción en pie y modal, con consentimiento explícito y ciudad habilitada.
   Se registra el consentimiento sin crear cuentas ni enviar campañas.

## Reversión

Revertir el cambio de interfaz en Git y volver a publicar la versión anterior.
Conservar las tablas con evidencia. Si se requiere retirar el acceso, revocar EXECUTE
a anon y authenticated en las funciones de S11 tanto públicas como privadas.
No borrar registros de aceptación ni intentar restaurar sesiones cerradas.
