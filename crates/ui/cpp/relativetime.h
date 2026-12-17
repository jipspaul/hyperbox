#pragma once

#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtQml/qqmlregistration.h>
#include <memory>
// ICU's C API: Windows ships ICU with the C API only (icu.h, Windows 10 1903 and later).
#ifdef Q_OS_WIN
#include <icu.h>
#else
#include <unicode/ureldatefmt.h>
#endif

// ICU supplies locale-specific word order, number formatting and plural forms.
class RelativeTime : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
public:
    Q_INVOKABLE QString format(qint64 seconds, qint64 nowSeconds, const QString &localeName);

private:
    struct Close {
        void operator()(URelativeDateTimeFormatter *formatter) const { ureldatefmt_close(formatter); }
    };
    QString cachedLocale;
    std::unique_ptr<URelativeDateTimeFormatter, Close> formatter;
};
