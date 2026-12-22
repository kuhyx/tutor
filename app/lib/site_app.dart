/// True in the public browser build (`scripts/build_site_app.sh`): no PC, no
/// account, everything kept in the browser (`lib/site/`).
const siteApp = bool.fromEnvironment('SITE_APP');
