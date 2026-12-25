using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;

namespace Command.Lib
{
    /// <summary>
    /// Traducao dos textos que o servidor manda para o app. O texto-fonte continua em portugues
    /// no codigo; L.T("...") devolve a versao em ingles quando a requisicao pediu ingles
    /// (Accept-Language: en...) e existe traducao em Localization.en.cs. Sem traducao, fica o
    /// portugues -- nunca quebra.
    ///
    /// O idioma e por requisicao (AsyncLocal), marcado pelo middleware UseLanguage. Fora de uma
    /// requisicao (servicos em segundo plano, SignalR) vale portugues.
    /// </summary>
    public static partial class L
    {
        private static readonly AsyncLocal<string?> _language = new();

        public static bool English
        {
            get => string.Equals(_language.Value, "en", StringComparison.OrdinalIgnoreCase);
            set => _language.Value = value ? "en" : null;
        }

        public static bool Spanish
        {
            get => string.Equals(_language.Value, "es", StringComparison.OrdinalIgnoreCase);
            set => _language.Value = value ? "es" : null;
        }

        /// <summary>Textos da bandeja e das janelas locais seguem o idioma do Windows.</summary>
        public static string Ui(string pt)
        {
            var language = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            if (language == "en") return En.TryGetValue(pt, out var en) ? en : pt;
            if (language == "es")
                return EsUi.TryGetValue(pt, out var es)
                    ? es
                    : En.TryGetValue(pt, out var fallback) ? fallback : pt;
            return pt;
        }

        public static string Ui(string pt, params (string key, object? value)[] args)
        {
            var text = Ui(pt);
            foreach (var (key, value) in args)
                text = text.Replace("{" + key + "}", value?.ToString() ?? "");
            return text;
        }

        public static string T(string pt)
        {
            if (English) return En.TryGetValue(pt, out var en) ? en : pt;
            if (Spanish) return EsUi.TryGetValue(pt, out var es) ? es : pt;
            return pt;
        }

        /// <summary>Traduz e depois troca os {chave} pelos valores.</summary>
        public static string T(string pt, params (string key, object? value)[] args)
        {
            var text = T(pt);
            foreach (var (key, value) in args)
                text = text.Replace("{" + key + "}", value?.ToString() ?? "");
            return text;
        }

        /// <summary>Versao que aceita null (campos opcionais do schema).</summary>
        public static string? TOrNull(string? pt) => pt == null ? null : T(pt);

        /// <summary>Primeira preferencia do Accept-Language comeca com "en"?</summary>
        public static bool IsEnglish(string? acceptLanguage)
        {
            if (string.IsNullOrWhiteSpace(acceptLanguage)) return false;
            var first = acceptLanguage.Split(',')[0].Split(';')[0].Trim();
            return first.StartsWith("en", StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>Primeira preferencia do Accept-Language comeca com "es"?</summary>
        public static bool IsSpanish(string? acceptLanguage)
        {
            if (string.IsNullOrWhiteSpace(acceptLanguage)) return false;
            var first = acceptLanguage.Split(',')[0].Split(';')[0].Trim();
            return first.StartsWith("es", StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>Marca o idioma da requisicao para L.T.</summary>
        public static IApplicationBuilder UseLanguage(this IApplicationBuilder app) =>
            app.Use(async (HttpContext ctx, Func<Task> next) =>
            {
                var acceptLanguage = ctx.Request.Headers.AcceptLanguage.ToString();
                if (IsEnglish(acceptLanguage))
                {
                    _language.Value = "en";
                }
                else if (IsSpanish(acceptLanguage))
                {
                    _language.Value = "es";
                }
                else
                {
                    _language.Value = null;
                }
                await next();
            });
    }
}
