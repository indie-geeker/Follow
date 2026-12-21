using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class ProtectDirectSyncAndTrackRevisionAudit : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_TrackAudioRevisions_Tracks_TrackId",
                table: "TrackAudioRevisions");

            migrationBuilder.AddColumn<bool>(
                name: "MetadataLocked",
                table: "Tracks",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AlterColumn<Guid>(
                name: "TrackId",
                table: "TrackAudioRevisions",
                type: "uuid",
                nullable: true,
                oldClrType: typeof(Guid),
                oldType: "uuid");

            migrationBuilder.AddColumn<Guid>(
                name: "OriginalTrackId",
                table: "TrackAudioRevisions",
                type: "uuid",
                nullable: false,
                defaultValue: new Guid("00000000-0000-0000-0000-000000000000"));

            migrationBuilder.Sql("""
                UPDATE "TrackAudioRevisions" SET "OriginalTrackId" = "TrackId";
                """);

            migrationBuilder.AddColumn<string>(
                name: "FailureDetailsJson",
                table: "LibrarySyncRuns",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "ForceMissing",
                table: "LibrarySyncRuns",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "MissingCircuitBreakerTripped",
                table: "LibrarySyncRuns",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "OverwriteMetadata",
                table: "LibrarySyncRuns",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddForeignKey(
                name: "FK_TrackAudioRevisions_Tracks_TrackId",
                table: "TrackAudioRevisions",
                column: "TrackId",
                principalTable: "Tracks",
                principalColumn: "Id",
                onDelete: ReferentialAction.SetNull);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql("""
                DO $$
                BEGIN
                    IF EXISTS (SELECT 1 FROM "TrackAudioRevisions" WHERE "TrackId" IS NULL) THEN
                        RAISE EXCEPTION 'Cannot restore required TrackId after deleting tracks with retained audio revisions.';
                    END IF;
                END $$;
                """);

            migrationBuilder.DropForeignKey(
                name: "FK_TrackAudioRevisions_Tracks_TrackId",
                table: "TrackAudioRevisions");

            migrationBuilder.DropColumn(
                name: "MetadataLocked",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "OriginalTrackId",
                table: "TrackAudioRevisions");

            migrationBuilder.DropColumn(
                name: "FailureDetailsJson",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "ForceMissing",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "MissingCircuitBreakerTripped",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "OverwriteMetadata",
                table: "LibrarySyncRuns");

            migrationBuilder.AlterColumn<Guid>(
                name: "TrackId",
                table: "TrackAudioRevisions",
                type: "uuid",
                nullable: false,
                defaultValue: new Guid("00000000-0000-0000-0000-000000000000"),
                oldClrType: typeof(Guid),
                oldType: "uuid",
                oldNullable: true);

            migrationBuilder.AddForeignKey(
                name: "FK_TrackAudioRevisions_Tracks_TrackId",
                table: "TrackAudioRevisions",
                column: "TrackId",
                principalTable: "Tracks",
                principalColumn: "Id",
                onDelete: ReferentialAction.Restrict);
        }
    }
}
