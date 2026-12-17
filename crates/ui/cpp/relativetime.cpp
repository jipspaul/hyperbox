#include "relativetime.h"
#include <QtCore/QDateTime>
#include <iterator>

QString RelativeTime::format(qint64 seconds, qint64 nowSeconds, const QString &localeName)
{
    UErrorCode error = U_ZERO_ERROR;
    if (!formatter || cachedLocale != localeName) {
        formatter.reset(ureldatefmt_open(localeName.toLatin1().constData(), nullptr,
                                         UDAT_STYLE_SHORT, UDISPCTX_CAPITALIZATION_NONE, &error));
        if (U_FAILURE(error)) {
            formatter.reset();
            return {};
        }
        cachedLocale = localeName;
    }

    const auto elapsed = qAbs(seconds - nowSeconds);
    UChar result[128];
    int32_t length = 0;
    if (elapsed < 60) {
        // A zero offset in seconds is "now".
        length = ureldatefmt_format(formatter.get(), 0.0, UDAT_REL_UNIT_SECOND, result,
                                    std::size(result), &error);
    } else {
        auto count = elapsed / 60;
        auto unit = UDAT_REL_UNIT_MINUTE;
        if (elapsed >= 86400) {
            const auto earlier = QDateTime::fromSecsSinceEpoch(qMin(seconds, nowSeconds)).date();
            const auto later = QDateTime::fromSecsSinceEpoch(qMax(seconds, nowSeconds)).date();
            int months = (later.year() - earlier.year()) * 12 + later.month() - earlier.month();
            if (earlier.addMonths(months) > later) --months;
            if (months >= 12) {
                count = months / 12;
                unit = UDAT_REL_UNIT_YEAR;
            } else if (months >= 1) {
                count = months;
                unit = UDAT_REL_UNIT_MONTH;
            } else {
                count = qMax<qint64>(1, earlier.daysTo(later));
                unit = UDAT_REL_UNIT_DAY;
            }
        } else if (elapsed >= 3600) {
            count = elapsed / 3600;
            unit = UDAT_REL_UNIT_HOUR;
        }
        length = ureldatefmt_formatNumeric(formatter.get(),
                                           double(seconds < nowSeconds ? -count : count), unit,
                                           result, std::size(result), &error);
    }
    if (U_FAILURE(error))
        return {};
    return QString::fromUtf16(reinterpret_cast<const char16_t *>(result), length);
}
