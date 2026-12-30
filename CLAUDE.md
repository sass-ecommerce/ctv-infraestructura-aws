# CLAUDE.md

## Backend de Terraform

`infra/backend.tf` declara un backend `s3` sin `bucket`/`key` hardcodeados a propósito — esos valores se inyectan vía `-backend-config` en el pipeline de CI (`.github/workflows/`), no localmente.

**No intentar `terraform init`/`plan`/`apply` contra el backend real desde el entorno local.** No hay credenciales de AWS ni bucket de state disponibles aquí. Para verificar cambios de Terraform localmente, limitarse a:
- `terraform fmt -recursive`
- `terraform validate` a nivel de módulo individual, con `terraform init -backend=false` dentro del módulo (por ejemplo `modules/cloudfront/`)

`terraform validate` en la raíz de `infra/` va a fallar por el backend incompleto (falta `bucket`/`key`) incluso con `-backend=false` — es un falso negativo esperado de este repo, no un error real de la configuración. No hay que "arreglarlo" agregando bucket/key dummy ni tocando `backend.tf`.

El plan real (`terraform plan`) se ejecuta en CI, donde sí están las credenciales y el `-backend-config` correcto.

## Tablas DynamoDB (CQRS)

Cada módulo que se migra desde Postgres (backend Nest) tiene dos tablas:

- `ctv-tbl-<entidad>-write-<env>`: fuente de verdad, la escribe solo la Lambda de la API del módulo. PITR y protección contra borrado activados. Su stream (`NEW_AND_OLD_IMAGES`) alimenta a la Lambda que publica los eventos `<entidad>.*` en EventBridge.
- `ctv-tbl-<entidad>-read-<env>`: proyección para lectura (tienda pública), la escriben solo los consumidores de EventBridge. Se puede reconstruir re-publicando los eventos.

Excepciones y particularidades:

- **users** tiene solo tabla de escritura (`ctv-tbl-users-write-<env>`, sin stream): ningún consumidor externo lee usuarios. La escriben `lambda-users-v1` y, por decisión explícita, también los triggers Post Confirmation y Post Authentication de `lambda-cognito-triggers-v1`, con el mismo formato de ítem.
- **users** y **tenants** usan claves genéricas `pk`/`sk`, porque el email y el dominio son únicos en todo el sistema y su reserva necesita su propia partición (`EMAIL#<email>`, `DOMAIN#<domain>`). La lectura de tenants (`ctv-tbl-tenants-read-<env>`) tiene como clave el dominio.
- El rol compartido tiene `cognito-idp:AdminUpdateUserAttributes` y `AdminDeleteUser` sobre el user pool: `custom:id`, `custom:tenantId`, nombres y borrado de cuenta los escriben las Lambdas, no el usuario.

Las tablas sin sufijo (`ctv-tbl-categories-<env>`, `ctv-tbl-users-<env>`, etc.) son el modelo de lectura anterior y se eliminan cuando sus Lambdas pasan a la tabla `-read-`. Para eliminar una tabla con `deletion_protection_enabled`, primero hay que desactivarlo en un apply aparte.

## Amplify Hosting (tienda pública)

`module.amplify_customer_web` (`modules/amplify_app`) publica `customer-web-chapa-tu-venta` con render en servidor: app, rama (`develop` → dev) y dominio con su comodín (`dev.chapatuventa.shop` y `*.dev.chapatuventa.shop`), porque cada tienda es un subdominio. Por ahora solo existe en dev (`local.customer_web_by_env`); prod se agrega con sus APIs.

- El DNS de `chapatuventa.shop` está en **Namecheap**, no en Route 53: el apply no espera la verificación (`wait_for_verification = false`) y los registros se crean a mano con los outputs `customer_web_certificate_dns_record` y `customer_web_dns_records`. No borrar el CNAME de validación: Amplify lo necesita para renovar el certificado.
- `amplify_github_token` sale del secret `AMPLIFY_GITHUB_TOKEN` (token fine-grained con Webhooks y Administration en lectura y escritura sobre `customer-web-chapa-tu-venta`). Solo se usa al crear la app, para el webhook y la deploy key del repo (`ignore_changes = [access_token]`); después se puede revocar.
- Las variables de entorno de la app se definen aquí. El build lo define `amplify.yml` en el repo de la app.

## Amplify Hosting (panel de vendedores)

`module.amplify_seller_web` publica `web-chapa-tu-venta` en `panel-dev.chapatuventa.shop` con el mismo módulo, sin comodín. Mismas reglas de DNS y de token que la tienda pública: antes del primer apply, el token de `AMPLIFY_GITHUB_TOKEN` debe tener acceso también a ese repo. Registros en los outputs `seller_web_*`.

## Cognito: un user pool, dos app clients

La app móvil y el panel web comparten el user pool `ctv-user-pool-<env>` (mismos usuarios, Google y triggers). Cada uno tiene su app client en `modules/cognito`:

- `ctv-app-client-<env>` (app), SSM `cognito/app-client-id`.
- `ctv-web-client-<env>` (panel `web-chapa-tu-venta`), SSM `cognito/web-client-id`: solo SRP, sesión de 7 días. Las URLs de regreso de Google salen de `local.seller_web_origins`; ahí va cada dominio del panel. La misma lista permite que el navegador suba fotos al bucket de productos (CORS, solo `PUT`).

`lambda-authorizer-v1` acepta los tokens de ambos: lee los dos parámetros, así que este repo se aplica primero.
