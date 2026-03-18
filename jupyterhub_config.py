import os
import subprocess
from oauthenticator.generic import GenericOAuthenticator
from dockerspawner import DockerSpawner

c = get_config()

# ===== Hub za reverse-proxy (TLS w NPM) =====

c.JupyterHub.bind_url = "http://0.0.0.0:8000"
c.JupyterHub.proxy_check_xsrf = False
c.JupyterHub.trusted_downstream_ips = ["0.0.0.0/0"]
c.JupyterHub.hub_ip = "jupyterhub"


# =========================
#  Authentik (OIDC)
# =========================

c.JupyterHub.authenticator_class = GenericOAuthenticator

c.GenericOAuthenticator.client_id = os.environ["AUTHENTIK_CLIENT_ID"]
c.GenericOAuthenticator.client_secret = os.environ["AUTHENTIK_CLIENT_SECRET"]
c.GenericOAuthenticator.oauth_callback_url = os.environ["AUTHENTIK_CALLBACK_URL"]

auth_public_url = os.environ.get("AUTHENTIK_PUBLIC_URL", "http://localhost:9000")
c.GenericOAuthenticator.authorize_url = f"{auth_public_url}/application/o/authorize/"
c.GenericOAuthenticator.token_url = "http://authentik-server:9000/application/o/token/"
c.GenericOAuthenticator.userdata_url = "http://authentik-server:9000/application/o/userinfo/"
c.GenericOAuthenticator.username_claim = "preferred_username"
c.GenericOAuthenticator.scope = ["openid", "profile", "email"]
c.GenericOAuthenticator.allow_all = True

# =========================
#  DockerSpawner
# =========================

c.JupyterHub.spawner_class = DockerSpawner
c.DockerSpawner.image = "jupyter/base-notebook:latest"
c.DockerSpawner.container_name_template = "jupyterhub-{username}"


c.DockerSpawner.network_name = "barmapol-migration_jupyterhub_network"
c.DockerSpawner.use_internal_ip = True
c.DockerSpawner.remove_containers = True

# ===== TRWAŁE home'y na EBS =====

c.DockerSpawner.notebook_dir = "/home/{username}"
c.DockerSpawner.volumes = {
    "/mnt/data/jupyterhub/users/{username}": "/home/{username}"
}

def ensure_user_dir(spawner):
    d = f"/mnt/data/jupyterhub/users/{spawner.user.name}"
    os.makedirs(d, exist_ok=True)
    try:
        subprocess.run(["chown", "-R", "1000:100", d], check=False)
    except Exception:
        pass

c.Spawner.pre_spawn_hook = ensure_user_dir


c.DockerSpawner.extra_create_kwargs = {"user": "root"}


c.DockerSpawner.environment = {
    "JUPYTERHUB_API_URL": "http://jupyterhub:8000/hub/api",
    "NB_USER": lambda spawner: spawner.user.name,
    "NB_UID": "1000",
    "NB_GID": "100",
    "CHOWN_HOME": "yes",
    "CHOWN_HOME_OPTS": "-R",
}


c.DockerSpawner.cmd = ["start-singleuser.sh"]

# timeouty i culling
c.Spawner.start_timeout = 180
c.Spawner.http_timeout = 180
c.Spawner.args = [
    "--ServerApp.shutdown_no_activity_timeout=3600",
    "--MappingKernelManager.cull_idle_timeout=1800",
    "--MappingKernelManager.cull_interval=60",
    "--MappingKernelManager.cull_connected=True",
    "--ServerApp.websocket_max_message_size=104857600",
]

# =========================
# Idle culler
# =========================

c.JupyterHub.load_roles = [{
    "name": "idle-culler",
    "services": ["cull-idle"],
    "scopes": [
        "list:users",
        "read:users:activity",
        "read:servers",
        "access:servers",
        "admin:servers",
    ],
}]

c.JupyterHub.services = [{
    "name": "cull-idle",
    "command": [
        "python3", "-m", "jupyterhub_idle_culler",
        "--timeout=3600", "--cull-every=600",
        "--concurrency=20", "--cull-users",
        "--remove-named-servers", "--max-age=0",
    ],
}]

# =========================
# Storage JupyterHub
# =========================

c.JupyterHub.cookie_secret_file = "/data/jupyterhub_cookie_secret"
c.JupyterHub.db_url = "sqlite:////data/jupyterhub.sqlite"
