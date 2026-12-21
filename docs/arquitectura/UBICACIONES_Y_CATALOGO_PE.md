# Ubicaciones y catálogo de Perú

Actualización del 20 de diciembre de 2026 (Lima). Esta entrega amplía S11. La validación de pagos de S12 continúa pendiente.

## Flujo de ubicación

1. Sin una preferencia guardada se abre Perú y Lima. Con autorización del navegador, se sugiere la capital distrital más cercana. El usuario confirma la selección. Los datos de posición se procesan en el navegador.
2. País → Departamento → Provincia → Ciudad / Distrito. Solo Perú está disponible. Los otros 13 países muestran el aviso de próxima apertura y mantienen la selección peruana.
3. «Agregar otras ciudades de interés» permite buscar un distrito por nombre o filtrar en cascada. Se admiten 30 ubicaciones, incluida la principal. Se pueden quitar las adicionales sin tocar la principal.
4. El navegador guarda los códigos UBIGEO. En cuentas de comprador con perfil completo, la RPC tazmany_location_preferences guarda los distritos y sincroniza las provincias mediante tazmany_account. El catálogo prioriza coincidencias y conserva visibles las demás ofertas.

## Datos y alcance

- 25 departamentos o ámbitos equivalentes, 196 provincias y 1.893 distritos de la migración peruana del proyecto. Se cruzaron por código y nombre con [UBIGEO aumentado](https://github.com/jmcastagnetto/ubigeo-peru-aumentado) y se obtuvieron 1.862 puntos aproximados. Los 31 distritos restantes también están disponibles manualmente.
- Límites simplificados de [Natural Earth](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_110m_admin_0_countries.geojson). En costas, fronteras y áreas extensas hay que confirmar la sugerencia. Banderas locales de [flag-icons](https://github.com/lipis/flag-icons), licencias en assets/location/LICENSE.txt.
- Migración 20261221003907_tazmany_locations_and_editorial_catalog.sql ya registrada. No repetir. Las tablas privadas catalog_publications y district_preferences tienen RLS. El catálogo público tazmany_s12_catalog combina las campañas autorizadas y las fichas informativas. Estas últimas no simulan inventario, pagos, reseñas, cashback ni membresías.
- La tarifa es la base publicada por producto en su moneda original. Se calcula en unidades menores, redondeando base × 0,90. No incluye mejoras, variantes de habitación, complementos o reparto. Los viajes internacionales se venden en Perú y muestran el destino en la ficha. Las tarifas referenciales requieren confirmación del operador. Hay imágenes ilustrativas de categoría cuando falta la foto individual.
- Prueba independiente de S/ 3 en sandbox bajo My Cusco Trip, enviada a revisión sin modificar el expediente ni la prueba original. Requiere aprobación del comercio y campaña, y configuración de Mercado Pago TEST para comprar. Solo un superadministrador podrá verla en el catálogo una vez aprobada. Se configuró una unidad por cliente, 20 de prueba y un año de vigencia.
- Validación local mediante npm run verify. Publicar la raíz de main en Pages o dist/github cuando se usen artefactos. Para retirar una ficha, cambiar enabled en catalog_publications y refrescar la caché. La importación es una instantánea y no se actualiza automáticamente.

## Fuentes comerciales

- [latamexpeditions / assets/data/catalog.json](https://github.com/jeffersonmgr07/latamexpeditions/blob/be830876fe0015698f68e5cabdd64ac3bd8cf132/assets/data/catalog.json)
- [perunature / assets/data/tours-peru-catalog.json](https://github.com/jeffersonmgr07/perunature/blob/4584d7cb0c294143205c69165f7af231cddfde1f/assets/data/tours-peru-catalog.json)
- [mycuscotrip / assets/js/pages/cusco-fixed-variants-data.js](https://github.com/jeffersonmgr07/mycuscotrip/blob/0f4769a5409b01c55e00a32096d606abc0aeb171/assets/js/pages/cusco-fixed-variants-data.js)
- [mycuscotrip / assets/js/pages/cusco-5d4n-unico.js](https://github.com/jeffersonmgr07/mycuscotrip/blob/0f4769a5409b01c55e00a32096d606abc0aeb171/assets/js/pages/cusco-5d4n-unico.js)
- [PachaEats / Jijunas.html](https://github.com/jeffersonmgr07/PachaEats/blob/19a186268b8c20202ada0b0b2f971212df45bbd1/Jijunas.html)
- [PachaEats / PachaWok.html](https://github.com/jeffersonmgr07/PachaEats/blob/19a186268b8c20202ada0b0b2f971212df45bbd1/PachaWok.html)

## Portada y precios en soles

El carrusel cambia cada 5,5 segundos. Las flechas permiten recorrerlo y el botón de pausa detiene la rotación. Cada foto abre la ficha correspondiente. Si una publicación se retira, se omite en la siguiente actualización del catálogo. Las imágenes de viaje proceden de Latam Expeditions y la foto de alitas fue proporcionada por el responsable del proyecto.

| Orden | Oferta | Tarifa descontada de origen | Precio en portada y ficha |
|---|---|---:|---:|
| 1 | Guatapé y Medellín · 6 días | USD 476.10 | S/ 1,649.90 por persona |
| 2 | Jijunas · Alitas BBQ con papas | S/ 22.41 | S/ 21.90 por porción |
| 3 | Iguazú y Buenos Aires · 5 días | USD 801.00 | S/ 2,779.90 por persona |

Las 20 tarifas editoriales en USD se convierten al [tipo de venta SUNAT del 20 de diciembre de 2026](https://chequea.pe/tipo-de-cambio-sunat/2026/diciembre/) de S/ 3.478 por dólar. La tarifa regular se muestra al céntimo. El importe con descuento baja hasta la primera terminación 9.90. En soles solo se ajustan las alitas BBQ a la terminación .90. El descuento se calcula sobre los precios visibles y se muestra al entero más cercano.

La cotización es fija. Al actualizarla en assets/hero/slider.js, cambiar también la versión de publicCacheKey en ambas páginas, actualizar pruebas y verificar el tarifario. Las tarifas base en Supabase se conservan. Los importes de compra de campañas y las pruebas de S/ 3 quedan fuera de esta conversión.

## Tarifario de origen antes de la conversión y del redondeo

| Marca | Producto | Moneda | Base | Tazmany |
|---|---|---|---:|---:|
| Jijunas | Alitas BBQ | PEN | 24.90 | 22.41 |
| Jijunas | Hamburguesa clásica | PEN | 11.90 | 10.71 |
| Jijunas | Alitas Broaster | PEN | 23.90 | 21.51 |
| Jijunas | Alitas Hot BBQ | PEN | 24.90 | 22.41 |
| Jijunas | Alitas Orientales | PEN | 24.90 | 22.41 |
| Jijunas | Alitas Buffalo | PEN | 24.90 | 22.41 |
| Jijunas | Alitas Acevichadas | PEN | 25.90 | 23.31 |
| Jijunas | Alitas Jack Daniel's | PEN | 24.90 | 22.41 |
| Jijunas | Hamburguesa Chicken Crunch | PEN | 10.90 | 9.81 |
| Jijunas | Hamburguesa Cheese Burger | PEN | 12.90 | 11.61 |
| Jijunas | Hamburguesa Bacon Burger | PEN | 13.90 | 12.51 |
| Jijunas | Hamburguesa Cheese Bacon | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa Cheese Bacon BBQ | PEN | 15.90 | 14.31 |
| Jijunas | Hamburguesa Double Cheese | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa Royal | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa Royal Bacon | PEN | 15.90 | 14.31 |
| Jijunas | Hamburguesa Royal Especial | PEN | 19.90 | 17.91 |
| Jijunas | Hamburguesa La Hawaiana | PEN | 13.90 | 12.51 |
| Jijunas | Hamburguesa La Hawaiana Bacon | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa La Huachana | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa La Parrillera | PEN | 14.90 | 13.41 |
| Jijunas | Hamburguesa A lo pobre | PEN | 17.90 | 16.11 |
| Latam Expeditions | Cartagena Esencial · 4D/3N | USD | 349.00 | 314.10 |
| Latam Expeditions | Buenos Aires e Iguazú · 5D/4N | USD | 890.00 | 801.00 |
| Latam Expeditions | Medellín Esencial · 4D/3N | USD | 299.00 | 269.10 |
| Latam Expeditions | Medellín Cultural y Cafetera · 5D/4N | USD | 399.00 | 359.10 |
| Latam Expeditions | Medellín, Guatapé y Pueblos de Antioquia · 6D/5N | USD | 529.00 | 476.10 |
| Latam Expeditions | Cartagena Caribe · 5D/4N | USD | 469.00 | 422.10 |
| Latam Expeditions | Cartagena Islas Premium · 5D/4N | USD | 599.00 | 539.10 |
| Latam Expeditions | Cartagena y Santa Marta · 6D/5N | USD | 649.00 | 584.10 |
| Latam Expeditions | Medellín y Eje Cafetero · 6D/5N | USD | 549.00 | 494.10 |
| Latam Expeditions | Medellín y Cartagena · 6D/5N | USD | 649.00 | 584.10 |
| Latam Expeditions | Bogotá y Medellín · 6D/5N | USD | 649.00 | 584.10 |
| Latam Expeditions | Bogotá, Medellín y Cartagena · 8D/7N | USD | 949.00 | 854.10 |
| My Cusco Trip | Cusco y Machu Picchu · 4 días y 3 noches | PEN | 625.00 | 562.50 |
| My Cusco Trip | Cusco y Machu Picchu · 5 días y 4 noches | PEN | 730.00 | 657.00 |
| My Cusco Trip | Cusco y Machu Picchu · 6 días y 5 noches | PEN | 855.00 | 769.50 |
| Pacha Wok | Arroz Chaufa | PEN | 18.00 | 16.20 |
| Pacha Wok | Combo personal Clásico | PEN | 14.90 | 13.41 |
| Pacha Wok | Combo para 2 | PEN | 44.90 | 40.41 |
| Pacha Wok | Wantan frito | PEN | 9.00 | 8.10 |
| Pacha Wok | Wantanes Pacha Wok | PEN | 7.00 | 6.30 |
| Pacha Wok | Sopa Wantán | PEN | 15.00 | 13.50 |
| Pacha Wok | Sopa Pac Pow | PEN | 17.00 | 15.30 |
| Pacha Wok | Sopa Womín | PEN | 16.00 | 14.40 |
| Pacha Wok | Sopa Fuchifú | PEN | 17.00 | 15.30 |
| Pacha Wok | Aeropuerto | PEN | 20.00 | 18.00 |
| Pacha Wok | Tallarín saltado | PEN | 18.00 | 16.20 |
| Pacha Wok | Combinado | PEN | 20.00 | 18.00 |
| Pacha Wok | Tipakay | PEN | 20.00 | 18.00 |
| Pacha Wok | Chijaukay | PEN | 20.00 | 18.00 |
| Pacha Wok | Pollo con verduras | PEN | 19.00 | 17.10 |
| Pacha Wok | Pollo con piña | PEN | 21.00 | 18.90 |
| Pacha Wok | Kam lú wantan | PEN | 21.00 | 18.90 |
| Pacha Wok | Tallarín Taypá | PEN | 33.00 | 29.70 |
| Pacha Wok | Lomo chaufero | PEN | 24.00 | 21.60 |
| Pacha Wok | Aeropuer-TOP | PEN | 39.90 | 35.91 |
| Pacha Wok | Combo familiar 1 | PEN | 135.00 | 121.50 |
| Pacha Wok | Combo familiar 2 | PEN | 145.00 | 130.50 |
| Pacha Wok | Combo para 8 | PEN | 160.00 | 144.00 |
| Peru Nature | Huaraz Clásico 4D/3N: Llanganuco, Chavín, Pastoruri y City Tour | USD | 159.00 | 143.10 |
| Peru Nature | Tarapoto Esencial 3D/2N: Lamas, Laguna Azul y Ahuashiyacu | USD | 165.00 | 148.50 |
| Peru Nature | Cañón del Colca 2D/1N | USD | 89.00 | 80.10 |
| Peru Nature | Cordillera Azul Expedición 4D/3N desde Tarapoto | USD | 480.00 | 432.00 |
| Peru Nature | Santa Cruz Trek en Parque Nacional Huascarán 4D/3N | USD | 399.00 | 359.10 |
| Peru Nature | Huaraz Lagunas + Trekking Laguna 69 4D/3N | USD | 159.00 | 143.10 |
| Peru Nature | Huaraz Express 2D/1N: Llanganuco y Chavín | USD | 84.00 | 75.60 |
| Peru Nature | Huaraz Paraíso Natural 3D/2N | USD | 116.00 | 104.40 |
