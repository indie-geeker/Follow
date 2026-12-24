using System.Reflection;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Query.SqlExpressions;

namespace Follow.Infrastructure.Data;

/// <summary>
/// Sort order for names people read. PostgreSQL's default collation does not order Chinese by
/// pinyin, so lists sorted by title or name ask for it explicitly.
/// </summary>
public static class NameCollation
{
    /// <summary>Shipped with every PostgreSQL built with ICU, which the official images are.</summary>
    public const string Pinyin = "zh-x-icu";

    /// <summary>
    /// Use inside OrderBy. Becomes a COLLATE clause in SQL; providers that run the query in
    /// memory call this body and keep their own order.
    /// </summary>
    public static string ByPinyin(string name) => name;

    public static void Register(ModelBuilder modelBuilder) => modelBuilder
        .HasDbFunction(typeof(NameCollation).GetMethod(nameof(ByPinyin), BindingFlags.Public | BindingFlags.Static)!)
        .HasTranslation(arguments => new CollateExpression(arguments[0], Pinyin));
}
