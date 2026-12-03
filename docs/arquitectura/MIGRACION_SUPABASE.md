# Migración de Tazmany a Supabase — preparación 01

Estado: borrador de esquema PostgreSQL en GitHub. No se ha aplicado a ninguna base ni se ha cambiado el backend de producción.

## Destino
Proyecto independiente Tazmany. Confirmar organización y coste antes de crearlo. Nunca instalar estas tablas en el proyecto Pacha Eats. Región preferida São Paulo si disponible.

## Diseño
Conservar frontend, dominio, estilos y reglas de Tazmany. Supabase Auth sustituirá sesiones/OTP propios; los usuarios existentes deberán vincularse por correo verificado y volver a autenticarse. No copiar códigos OTP, tokens, hashes de sesión ni claves. Los datos de comercio y clientes se importarán con un mapa de IDs legado/UUID, previa revisión de registros demo y autorización de acceso a la hoja maestra. No subir datos privados a GitHub.

El esquema de preparación usa unidades menores enteras por moneda, claves foráneas, historial de versiones, referencias entre campañas y sedes, reservas, identificadores únicos de pagos/cupones y libro de cashback. La política conserva 10% comisión, liquidación semanal tras canje, cashback 1% público/3% Club al pago confirmado, vigencia 180 días, aprobación manual y uso exclusivo en compras. Checkout y proveedores deshabilitados. BOLD es solo una alternativa futura por verificar.

## Orden de ejecución
1. Crear proyecto dedicado y verificar estado healthy. Aplicar y probar el esquema en ese destino; verificar RLS y permisos.
2. Completar esquema operativo (expedientes, datos privados, contratos, aceptación legal, cuentas bancarias, eventos y trazabilidad, Club, soporte y reservas de servicios). Crear almacenamiento privado con permisos específicos.
3. Crear funciones transaccionales para alta y aprobación, campañas versionadas, inventario y pedidos; implementar API con autenticación, autorización por negocio y auditoría. No exponer el esquema privado a la Data API sin diseño explícito.
4. Implementar autenticación OTP/Google, SMTP, roles administrativos, perfiles y catálogo público; adaptar la interfaz existente en un entorno de prueba.
5. Migrar datos reales de Sheets con respaldo y conciliación de conteos, importes e IDs; excluir datos demo y credenciales. Documentos privados se transfieren a Storage con acceso controlado. No migrar sesiones.
6. Mercado Pago sandbox: firma de webhooks, consulta del pago a proveedor, idempotencia y transacción atómica para stock, cupón y cashback. Procesar expiraciones, reembolsos y conciliación. BOLD queda deshabilitado hasta validar API y condiciones peruanas.
7. Canje de cupón con control de titularidad, sede, vigencia y bloqueo de doble canje; liquidación semanal solo tras canje. Validar impuestos, responsabilidad de fondos y devolución antes de producción.
8. Pruebas de concurrencia, aislamiento entre comercios, seguridad y comparación del catálogo. Cambiar frontend a Supabase solo tras aceptación; mantener Apps Script como ruta de retorno durante el corte controlado, sin dos fuentes simultáneas de escritura financiera.

## Límites actuales
El SQL en `supabase/preparation/001_foundation.sql` es una propuesta inicial, no una migración ejecutada ni un backend completo. Las restricciones por fila quedan cerradas a clientes por defecto. Falta validar contra una instancia PostgreSQL real, implementar todas las operaciones y determinar si la política de IGV se incorpora en la comisión. No hay transferencia de dinero ni cambio de DNS.
