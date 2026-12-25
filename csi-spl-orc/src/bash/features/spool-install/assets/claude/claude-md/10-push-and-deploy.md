> Generated from qto doc `a4d52913-ddb5-4f7f-b2b1-a92ec715d24f`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-88aab076-5848-44e2-941f-2f84675fcf19"></a>
## Push trunk and deploy both environments

Standing order: when your work is ready to land, `git fetch` + `git pull --rebase origin master` (or `main`), then push directly to trunk (no PR, no force-push, no hard-reset or delete of trunk).
Deploy both `dev` and `prd` with the project's deploy action without waiting for a second approval, sequential if they share a build dir (for `csi-web-wui`: `ENV=dev` then `ENV=prd` `./run -a do_gcp_deploy_wui` from `csi-web-utl` with `APP_PATH=/opt/csi/csi-web ORG=csi APP=web CON_WUI=con-csi-web-wui`).
