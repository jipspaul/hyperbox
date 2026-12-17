#include "taskbar.h"

#include <QtCore/QAbstractNativeEventFilter>
#include <QtCore/QCoreApplication>
#include <QtCore/QPointer>
#include <QtGui/QColor>
#include <QtGui/QFont>
#include <QtGui/QImage>
#include <QtGui/QPainter>
#include <QtGui/QWindow>
#include <QtQml/QQmlApplicationEngine>

#include <windows.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <windowsx.h>

#include <optional>

namespace {

constexpr UINT TRAY_MESSAGE = WM_APP + 1;
constexpr UINT TRAY_ID = 1;
// The menu's commands; each is its choice's tag plus one (platform/windows/tray.rs).
constexpr UINT OPEN = 2;
constexpr UINT COMPOSE = 3;
constexpr UINT QUIT = 4;
// The Toggle choice's tag: a click on the icon.
constexpr std::uint8_t TOGGLE = 0;

struct Tray {
    HWND window = nullptr;
    UINT taskbarCreated = 0;
    QString open, compose, quit, tip;
    QByteArray glyph;
    HICON icon = nullptr;
    std::optional<rust::Fn<void(std::uint8_t)>> action;
};

struct Badge {
    QPointer<QWindow> window;
    std::uint32_t count = 0;
    QString label;
    ITaskbarList3 *taskbar = nullptr;
    UINT buttonCreated = 0;
};

Tray &tray()
{
    static Tray t;
    return t;
}

Badge &badge()
{
    static Badge b;
    return b;
}

// The taskbar's own theme (Settings › Personalization › Colors › "Choose your default Windows
// mode"), which can differ from the apps' theme.
bool lightTaskbar()
{
    DWORD value = 0, size = sizeof(value);
    const auto status = RegGetValueW(
        HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &value, &size);
    return status == ERROR_SUCCESS && value != 0;
}

std::wstring wide(const QString &text)
{
    return text.toStdWString();
}

void copyTip(NOTIFYICONDATAW &data, const QString &tip)
{
    const auto text = wide(tip.left(int(std::size(data.szTip)) - 1));
    wcsncpy_s(data.szTip, text.c_str(), _TRUNCATE);
}

NOTIFYICONDATAW iconData()
{
    NOTIFYICONDATAW data {};
    data.cbSize = sizeof(data);
    data.hWnd = tray().window;
    data.uID = TRAY_ID;
    return data;
}

// The glyph in the taskbar's color: the coverage stays, white on a dark taskbar, black on a light.
void makeIcon()
{
    auto &t = tray();
    QImage image = QImage::fromData(t.glyph).convertToFormat(QImage::Format_ARGB32_Premultiplied);
    if (image.isNull())
        return;
    {
        QPainter painter(&image);
        painter.setCompositionMode(QPainter::CompositionMode_SourceIn);
        painter.fillRect(image.rect(), lightTaskbar() ? Qt::black : Qt::white);
    }
    if (t.icon)
        DestroyIcon(t.icon);
    t.icon = image.toHICON();
}

void addIcon()
{
    auto &t = tray();
    auto data = iconData();
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    data.uCallbackMessage = TRAY_MESSAGE;
    data.hIcon = t.icon;
    copyTip(data, t.tip);
    if (!Shell_NotifyIconW(NIM_ADD, &data))
        Shell_NotifyIconW(NIM_MODIFY, &data);
    data.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &data);
}

void updateIcon()
{
    auto &t = tray();
    auto data = iconData();
    data.uFlags = NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    data.hIcon = t.icon;
    copyTip(data, t.tip);
    Shell_NotifyIconW(NIM_MODIFY, &data);
}

void choose(std::uint8_t tag)
{
    if (tray().action)
        (*tray().action)(tag);
}

void showMenu(int x, int y)
{
    auto &t = tray();
    HMENU menu = CreatePopupMenu();
    AppendMenuW(menu, MF_STRING, OPEN, wide(t.open).c_str());
    AppendMenuW(menu, MF_STRING, COMPOSE, wide(t.compose).c_str());
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, QUIT, wide(t.quit).c_str());
    SetMenuDefaultItem(menu, OPEN, FALSE);
    // The menu closes on a click outside only while its owner is the foreground window.
    SetForegroundWindow(t.window);
    const UINT align = GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : TPM_LEFTALIGN;
    const auto command = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | align,
                                          x, y, t.window, nullptr);
    PostMessageW(t.window, WM_NULL, 0, 0);
    DestroyMenu(menu);
    if (command >= OPEN && command <= QUIT)
        choose(std::uint8_t(command - 1));
}

LRESULT CALLBACK trayProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
{
    auto &t = tray();
    if (message == TRAY_MESSAGE) {
        switch (LOWORD(lParam)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
            choose(TOGGLE);
            return 0;
        case WM_CONTEXTMENU:
            showMenu(GET_X_LPARAM(wParam), GET_Y_LPARAM(wParam));
            return 0;
        }
    } else if (message == t.taskbarCreated && t.taskbarCreated) {
        // Explorer started again: the notification area is new.
        addIcon();
    } else if (message == WM_SETTINGCHANGE && lParam
               && wcscmp(reinterpret_cast<LPCWSTR>(lParam), L"ImmersiveColorSet") == 0) {
        makeIcon();
        updateIcon();
    }
    return DefWindowProcW(window, message, wParam, lParam);
}

// A 32 px red disc with the count in white, as Windows draws an app's badge; the taskbar shows
// it at its overlay size.
HICON badgeIcon(std::uint32_t count)
{
    QImage image(32, 32, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.setPen(Qt::NoPen);
    painter.setBrush(QColor(196, 43, 28));
    painter.drawEllipse(image.rect());
    const auto text = count > 99 ? QStringLiteral("99+") : QString::number(count);
    QFont font(QStringLiteral("Segoe UI"));
    font.setBold(true);
    font.setPixelSize(text.size() == 1 ? 22 : text.size() == 2 ? 18 : 13);
    painter.setFont(font);
    painter.setPen(Qt::white);
    painter.drawText(image.rect(), Qt::AlignCenter, text);
    painter.end();
    return image.toHICON();
}

void applyBadge()
{
    auto &b = badge();
    if (!b.window || !b.window->handle())
        return;
    if (!b.taskbar) {
        if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&b.taskbar))))
            return;
        if (FAILED(b.taskbar->HrInit())) {
            b.taskbar->Release();
            b.taskbar = nullptr;
            return;
        }
    }
    HICON icon = b.count ? badgeIcon(b.count) : nullptr;
    b.taskbar->SetOverlayIcon(reinterpret_cast<HWND>(b.window->winId()), icon,
                              b.count ? wide(b.label).c_str() : nullptr);
    if (icon)
        DestroyIcon(icon);
}

// The taskbar makes a window's button again each time the window shows after it hid (the window
// hides on close while the tray icon shows), and the new button has no overlay: put it back.
class ButtonWatch : public QAbstractNativeEventFilter
{
public:
    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *) override
    {
        if (type != "windows_generic_MSG")
            return false;
        const auto *msg = static_cast<MSG *>(message);
        auto &b = badge();
        if (msg->message == b.buttonCreated && b.window
            && msg->hwnd == reinterpret_cast<HWND>(b.window->winId()))
            applyBadge();
        return false;
    }
};

} // namespace

bool hyperbox_app_tray_start(const QString &open, const QString &compose, const QString &quit,
                             rust::Fn<void(std::uint8_t)> action)
{
    auto &t = tray();
    if (t.window)
        return true;
    t.open = open;
    t.compose = compose;
    t.quit = quit;
    t.action = action;
    t.taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    WNDCLASSEXW windowClass {};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.lpfnWndProc = trayProc;
    windowClass.hInstance = GetModuleHandleW(nullptr);
    windowClass.lpszClassName = L"HyperboxTray";
    RegisterClassExW(&windowClass);
    // A hidden top-level window, not a message-only one: only top-level windows get the
    // broadcasts (TaskbarCreated, the theme change).
    t.window = CreateWindowExW(0, windowClass.lpszClassName, L"", WS_POPUP, 0, 0, 0, 0, nullptr,
                               nullptr, windowClass.hInstance, nullptr);
    if (!t.window)
        return false;
    // Explorer runs at a lower integrity level only in odd setups; let its broadcast through.
    ChangeWindowMessageFilterEx(t.window, t.taskbarCreated, MSGFLT_ALLOW, nullptr);
    addIcon();
    return true;
}

void hyperbox_app_tray_show(rust::Slice<const std::uint8_t> glyph, const QString &tip)
{
    auto &t = tray();
    t.glyph = QByteArray(reinterpret_cast<const char *>(glyph.data()), qsizetype(glyph.size()));
    t.tip = tip;
    makeIcon();
    if (t.window)
        updateIcon();
}

void hyperbox_app_taskbar_follow(QQmlApplicationEngine &engine)
{
    auto &b = badge();
    b.window = qobject_cast<QWindow *>(engine.rootObjects().value(0));
    b.buttonCreated = RegisterWindowMessageW(L"TaskbarButtonCreated");
    QCoreApplication::instance()->installNativeEventFilter(new ButtonWatch);
}

void hyperbox_app_taskbar_badge(std::uint32_t count, const QString &label)
{
    auto &b = badge();
    b.count = count;
    b.label = label;
    applyBadge();
}
