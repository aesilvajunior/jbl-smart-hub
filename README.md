# JBL Smart Hub (iOS)

Transforme sua **JBL Go 2** em uma central inteligente estilo Alexa / HomePod usando um iPhone como cérebro — **sem precisar de Mac** para compilar.

## Recursos

- **Áudio inteligente para JBL Go 2 (`BluetoothAudioManager`)**:
  - Detecta automaticamente sua JBL Go 2 conectada via Bluetooth.
  - Alterna entre **HFP** (microfone da JBL para ouvir você) e **A2DP** (alta qualidade para respostas em voz alta e alarmes).
  - Modo *keep-alive* silencioso para manter o hub ativo em segundo plano.
- **Ativação Híbrida**:
  - **Palavra de ativação** local no iPhone (padrão: `ei jbl`, `ok jbl`, `jarvis`, `alexa`).
  - **Botão físico Play/Pause da JBL Go 2** capturado via `MPRemoteCommandCenter`.
  - Modo somente botão físico (mantém A2DP HD 100% do tempo e economiza bateria da JBL).
- **Assistente de Voz com IA**:
  - Suporte nativo a **Google Gemini** (camada gratuita disponível) e **OpenAI (GPT)**.
  - Comandos locais rápidos mesmo sem chave de API: relógio, timers/alarmes e previsão do tempo (Open-Meteo, gratuito).
- **Casa Inteligente**:
  - **Home Assistant** (REST API com lista de dispositivos na tela inicial e controle por voz).
  - **Webhooks locais** (ESPHome, Tuya local, pontes MQTT HTTP).
  - **Atalhos da Apple (Shortcuts)** — permite acionar cenas e acessórios do **HomeKit** mesmo com conta Apple gratuita.
  - Código pronto para **HomeKit nativo** (`#if ENABLE_HOMEKIT`) caso você compile futuramente com conta Apple Developer paga.

## Como gerar o `.ipa` sem Mac (GitHub Actions)

1. Suba este repositório para o seu GitHub.
2. Abra a aba **Actions** no GitHub e execute o workflow **Build Unsigned iOS IPA** (ele também roda automaticamente a cada push na `main`).
3. Ao finalizar (~2 a 3 minutos), baixe o artefato **`JBLSmartHub-iOS-IPA`** e extraia o arquivo `JBLSmartHub.ipa`.

## Como instalar no iPhone pelo Windows

1. Baixe e instale o **[Sideloadly](https://sideloadly.io/)** (ou **AltStore / SideStore**) no Windows (junto com o iTunes oficial fora da Microsoft Store).
2. Conecte seu iPhone via cabo USB.
3. Arraste o arquivo `JBLSmartHub.ipa` para o Sideloadly, informe seu Apple ID e clique em **Start**.
4. No iPhone, vá em **Ajustes → Geral → Gestão de VPN e Dispositivo** e confie no certificado do seu Apple ID.
5. Pareie sua **JBL Go 2** no Bluetooth do iPhone, abra o **JBL Smart Hub** e toque em **Ativar Hub**.

## Configuração inicial no app

- Toque no ícone de engrenagem (Ajustes):
  - Cole sua chave da API do **Google Gemini** (gratuita em aistudio.google.com) ou da **OpenAI**.
  - (Opcional) Informe a URL e o *Long-Lived Access Token* do seu **Home Assistant**.
  - Escolha entre modo **Híbrido**, **Apenas Palavra de Ativação** ou **Apenas Botão da JBL**.
