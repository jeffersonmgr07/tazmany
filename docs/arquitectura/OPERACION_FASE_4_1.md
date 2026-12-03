# Tazmany — incremento operativo 4.1

## Política confirmada
Mercado Pago; comisión base 10% por venta (1000 puntos básicos); liquidación semanal tras canje; cashback 1% público / 3% Club después del pago aprobado, vigencia 180 días, solo compras; cupones vencidos conforme a condiciones y política de devolución; aprobación manual del comercio y de cada oferta. Club conserva las condiciones existentes.

## Implementación
- API de preferencias de ciudades autenticada y persistida, con máximo 30 ciudades; visitantes guardan sus preferencias en el navegador. Catálogo nacional priorizado por ciudad principal y adicionales.
- Oferta y orden con moneda derivada del mercado; metadatos de locale y unidades menores. Perú/PEN es el único mercado de compras habilitado. No hay conversión, traducción ni contabilidad multimoneda completas todavía.
- Geolocalización por permiso del navegador y confirmación de la sugerencia. No hay geolocalización IP ni cambio de idioma completo.
- Registro comercial con correo verificado, selección de ciudad/distrito, aprobación manual. La cobertura territorial depende del padrón de CITIES y DISTRICTS disponible en Sheets.
- Pausa, reactivación de versión aprobada pausada por comercio, archivado sin eliminar historial. Una pausa administrativa no puede ser levantada por comercio.
- Métricas desde órdenes pagadas, cupones y canjes registrados; no cifras simuladas en código de producción. Los datos demo preexistentes deben separarse antes de lanzar.
- Comisión nueva aplica a nuevas ofertas o borradores guardados de nuevo; revisar contratos y versiones ya publicados antes de migrarlos.

## Despliegue y controles
1. Respaldar Sheets y confirmar que se instaló la Fase 4.0.
2. Subir archivos src a Apps Script (clasp push), ejecutar setupTazmanyPhase41() como propietario; no ejecutar seedDemoData() sobre producción.
3. Crear versión de implementación Apps Script y publicar Worker desde worker/tazmany-api-relay.js manteniendo los secretos existentes.
4. Probar registro OTP, aprobación manual, selección geográfica, acciones de campañas y ambos dashboards.
5. Completar padrón de ciudades y distritos oficiales, revisar los contratos, comisiones e impuestos, verificar datos bancarios y retirar registros de demostración de producción.
6. Mantener CHECKOUT_ENABLED y CLUB_BILLING_ENABLED en false hasta pasar pagos sandbox, conciliación, emisión/canje, devoluciones, ledger de cashback y liquidaciones.

Las reglas financieras son configuración, no ejecución de pagos. No se han realizado cobros ni transferencias.
