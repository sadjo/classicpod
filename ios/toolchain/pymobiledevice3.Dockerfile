# pymobiledevice3 : installation d'une app (.ipa) sur l'iPhone en Wi-Fi (via netmuxd) ou en USB.
FROM python:3.12-slim
RUN pip install --no-cache-dir --root-user-action=ignore pymobiledevice3
ENTRYPOINT ["pymobiledevice3"]
