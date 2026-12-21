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
