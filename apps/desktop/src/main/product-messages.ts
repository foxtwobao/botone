import { brandCatalog, brandTemplate } from "@rakazo/core/product-messages";
import type { DesktopCatalogTag, DesktopMessages } from "./locale-catalogs.js";
import { loadDesktopCatalog } from "./locale-catalogs.js";

const permission =
  "Allow {bot} to run commands, access your files and use the network as you on this computer?";
const permissions: Record<DesktopCatalogTag, string> = {
  ar: permission,
  de: "Darf {bot} auf diesem Computer in deinem Namen Befehle ausführen, auf deine Dateien zugreifen und das Netzwerk nutzen?",
  es: "¿Permitir que {bot} ejecute comandos, acceda a tus archivos y use la red con tu cuenta en este equipo?",
  fr: "Autoriser {bot} à exécuter des commandes, à accéder à vos fichiers et à utiliser le réseau avec votre compte sur cet ordinateur ?",
  he: "לאפשר ל־{bot} להריץ פקודות, לגשת לקבצים שלך ולהשתמש ברשת במחשב הזה עם ההרשאות שלך?",
  hi: "क्या {bot} को इस कंप्यूटर पर आपके खाते से कमांड चलाने, आपकी फ़ाइलों तक पहुँचने और नेटवर्क का उपयोग करने की अनुमति दें?",
  id: permission,
  it: permission,
  ja: "{bot} がこのコンピュータであなたの権限でコマンドを実行し、ファイルやネットワークにアクセスすることを許可しますか？",
  ko: "{bot}이 이 컴퓨터에서 내 계정의 권한으로 명령을 실행하고 내 파일과 네트워크에 접근하도록 허용할까요?",
  nl: "Mag {bot} op deze computer met jouw account opdrachten uitvoeren, je bestanden openen en het netwerk gebruiken?",
  pl: "Czy zezwolić {bot} na wykonywanie poleceń, dostęp do Twoich plików i korzystanie z sieci na tym komputerze z uprawnieniami Twojego konta?",
  "pt-BR":
    "Permitir que {bot} execute comandos, acesse seus arquivos e use a rede com sua conta neste computador?",
  ru: "Разрешить {bot} выполнять команды, обращаться к вашим файлам и использовать сеть на этом компьютере от имени вашей учётной записи?",
  th: "อนุญาตให้ {bot} เรียกใช้คำสั่ง เข้าถึงไฟล์ของคุณ และใช้เครือข่ายด้วยสิทธิ์ของคุณบนคอมพิวเตอร์เครื่องนี้หรือไม่",
  tr: "{bot} bu bilgisayarda hesabınızın yetkileriyle komut çalıştırabilsin, dosyalarınıza erişebilsin ve ağı kullanabilsin mi?",
  uk: permission,
  vi: "Cho phép {bot} chạy lệnh, truy cập tệp của bạn và dùng mạng thay bạn trên máy tính này?",
  "zh-CN": "允许「{bot}」以你的身份在这台电脑上运行命令、访问文件和使用网络吗？",
  "zh-TW": "允許「{bot}」以你的身分在這台電腦上執行指令、存取檔案並使用網路嗎？",
};

// The English renderer has no language pack. Keep only IDs that need a display override.
const brandedIds = [
  "Can’t reach Rakazo Cloud",
  "Change Rakazo Server…",
  "Choose where Rakazo runs.",
  "Commands already work. To use apps, allow Accessibility and Screen Recording for Rakazo in System Settings, then restart Rakazo.",
  "Docker Desktop is a free app that runs Rakazo in the background. Install it and open it once.",
  "Downloading Rakazo failed. Check the internet connection, then retry.",
  "Downloading Rakazo images failed. Check the output below, then retry.",
  "Downloading Rakazo {version}…",
  "Downloading Rakazo…",
  "Move Rakazo to Applications to install updates.",
  "Open Rakazo",
  "Open in Rakazo",
  "Point and Ask works in other apps. Move Rakazo out of the way.",
  "Quit Rakazo",
  "Rakazo",
  "Rakazo Cloud",
  "Rakazo answered at {url}.",
  "Rakazo is ready.",
  "Rakazo is up to date.",
  "Rakazo needs Docker Desktop to run on this computer.",
  "Rakazo needs Docker to run on this computer.",
  "Rakazo services did not start. Check the output below, then retry.",
  "Rakazo stopped unexpectedly.",
  "Rakazo {version} is ready to install.",
  "Restart Rakazo",
  "Restart Rakazo to finish setup",
  "Return to Rakazo",
  "Run Rakazo without Docker?",
  "Set up Rakazo",
  "Setup could not start. Quit Rakazo and try again.",
  "Sign-in callback rejected. Return to Rakazo to retry.",
  "Starting Rakazo…",
  "That address did not respond like a Rakazo server.",
  "That address redirects elsewhere. Enter the final Rakazo server address.",
  "The app-managed Rakazo services are not ready. Retry setup.",
  "This update could not be verified. Reinstall Rakazo from a trusted download.",
  "To pick a region, allow Rakazo in System Settings > Privacy & Security > Screen Recording.",
  "To pick, allow Rakazo in System Settings > Privacy & Security > Accessibility.",
  "Welcome to Rakazo",
  "You can close this tab and return to Rakazo.",
  "Your Rakazo data is in a different computer runtime. Quit the one running, then retry.",
];
export const ENGLISH_MESSAGES: DesktopMessages = Object.fromEntries(
  brandedIds.map((id) => [id, brandTemplate(id)]),
);

export function desktopCatalog(
  locale: DesktopCatalogTag,
  messages: DesktopMessages,
): DesktopMessages {
  return {
    ...ENGLISH_MESSAGES,
    ...brandCatalog(messages),
    [permission]: permissions[locale],
  };
}

export function loadProductCatalog(locale: DesktopCatalogTag) {
  const messages = loadDesktopCatalog(locale);
  return messages && desktopCatalog(locale, messages);
}
