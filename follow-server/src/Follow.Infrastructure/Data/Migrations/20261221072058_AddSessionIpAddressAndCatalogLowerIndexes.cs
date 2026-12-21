using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddSessionIpAddressAndCatalogLowerIndexes : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "IpAddress",
                table: "UserSessions",
                type: "character varying(64)",
                maxLength: 64,
                nullable: true);

            migrationBuilder.Sql(
                """CREATE INDEX IF NOT EXISTS "IX_Artists_Name_Lower" ON "Artists" (LOWER("Name"));""");
            migrationBuilder.Sql(
                """CREATE INDEX IF NOT EXISTS "IX_Albums_ArtistId_Title_Lower" ON "Albums" ("ArtistId", LOWER("Title"));""");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""DROP INDEX IF EXISTS "IX_Albums_ArtistId_Title_Lower";""");
            migrationBuilder.Sql("""DROP INDEX IF EXISTS "IX_Artists_Name_Lower";""");

            migrationBuilder.DropColumn(
                name: "IpAddress",
                table: "UserSessions");
        }
    }
}
