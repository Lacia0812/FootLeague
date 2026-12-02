using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class MatchCenter : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "match_player_statistics",
                columns: table => new
                {
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    player_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    team_id = table.Column<Guid>(type: "uuid", nullable: false),
                    goals = table.Column<int>(type: "integer", nullable: false),
                    own_goals = table.Column<int>(type: "integer", nullable: false),
                    assists = table.Column<int>(type: "integer", nullable: false),
                    yellow_cards = table.Column<int>(type: "integer", nullable: false),
                    red_cards = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_match_player_statistics", x => new { x.fixture_id, x.player_id });
                    table.CheckConstraint("valid_match_player_statistics", "goals >= 0 AND own_goals >= 0 AND assists >= 0 AND yellow_cards >= 0 AND red_cards >= 0");
                    table.ForeignKey(
                        name: "FK_match_player_statistics_competition_team_players_player_id",
                        column: x => x.player_id,
                        principalTable: "competition_team_players",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_match_player_statistics_competition_teams_team_id_competiti~",
                        columns: x => new { x.team_id, x.competition_id },
                        principalTable: "competition_teams",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_match_player_statistics_fixtures_fixture_id_competition_id",
                        columns: x => new { x.fixture_id, x.competition_id },
                        principalTable: "fixtures",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "referee_assignments",
                columns: table => new
                {
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    referee_id = table.Column<Guid>(type: "uuid", nullable: false),
                    assigned_by = table.Column<Guid>(type: "uuid", nullable: false),
                    assigned_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_referee_assignments", x => x.fixture_id);
                    table.ForeignKey(
                        name: "FK_referee_assignments_fixtures_fixture_id_competition_id",
                        columns: x => new { x.fixture_id, x.competition_id },
                        principalTable: "fixtures",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_referee_assignments_users_assigned_by",
                        column: x => x.assigned_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_referee_assignments_users_referee_id",
                        column: x => x.referee_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "match_reports",
                columns: table => new
                {
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    status = table.Column<string>(type: "text", nullable: false),
                    version = table.Column<int>(type: "integer", nullable: false),
                    document = table.Column<string>(type: "jsonb", nullable: false),
                    home_score = table.Column<int>(type: "integer", nullable: false),
                    away_score = table.Column<int>(type: "integer", nullable: false),
                    edited_by = table.Column<Guid>(type: "uuid", nullable: true),
                    edited_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    submitted_by = table.Column<Guid>(type: "uuid", nullable: true),
                    submitted_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    confirmed_by = table.Column<Guid>(type: "uuid", nullable: true),
                    confirmed_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    returned_by = table.Column<Guid>(type: "uuid", nullable: true),
                    returned_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    return_reason = table.Column<string>(type: "text", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_match_reports", x => x.fixture_id);
                    table.CheckConstraint("valid_match_report_score", "home_score >= 0 AND away_score >= 0 AND version >= 0");
                    table.CheckConstraint("valid_match_report_status", "status IN ('DRAFT','PENDING','CONFIRMED')");
                    table.ForeignKey(
                        name: "FK_match_reports_referee_assignments_fixture_id",
                        column: x => x.fixture_id,
                        principalTable: "referee_assignments",
                        principalColumn: "fixture_id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_match_reports_users_confirmed_by",
                        column: x => x.confirmed_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_match_reports_users_edited_by",
                        column: x => x.edited_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_match_reports_users_returned_by",
                        column: x => x.returned_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_match_reports_users_submitted_by",
                        column: x => x.submitted_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "match_report_actions",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "text", nullable: false),
                    actor_id = table.Column<Guid>(type: "uuid", nullable: false),
                    at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    reason = table.Column<string>(type: "text", nullable: true),
                    snapshot = table.Column<string>(type: "jsonb", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_match_report_actions", x => x.id);
                    table.ForeignKey(
                        name: "FK_match_report_actions_match_reports_fixture_id",
                        column: x => x.fixture_id,
                        principalTable: "match_reports",
                        principalColumn: "fixture_id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_match_report_actions_users_actor_id",
                        column: x => x.actor_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateIndex(
                name: "IX_match_player_statistics_fixture_id_competition_id",
                table: "match_player_statistics",
                columns: new[] { "fixture_id", "competition_id" });

            migrationBuilder.CreateIndex(
                name: "IX_match_player_statistics_player_id",
                table: "match_player_statistics",
                column: "player_id");

            migrationBuilder.CreateIndex(
                name: "IX_match_player_statistics_team_id_competition_id",
                table: "match_player_statistics",
                columns: new[] { "team_id", "competition_id" });

            migrationBuilder.CreateIndex(
                name: "IX_match_report_actions_actor_id",
                table: "match_report_actions",
                column: "actor_id");

            migrationBuilder.CreateIndex(
                name: "IX_match_report_actions_fixture_id",
                table: "match_report_actions",
                column: "fixture_id");

            migrationBuilder.CreateIndex(
                name: "IX_match_reports_confirmed_by",
                table: "match_reports",
                column: "confirmed_by");

            migrationBuilder.CreateIndex(
                name: "IX_match_reports_edited_by",
                table: "match_reports",
                column: "edited_by");

            migrationBuilder.CreateIndex(
                name: "IX_match_reports_returned_by",
                table: "match_reports",
                column: "returned_by");

            migrationBuilder.CreateIndex(
                name: "IX_match_reports_submitted_by",
                table: "match_reports",
                column: "submitted_by");

            migrationBuilder.CreateIndex(
                name: "IX_referee_assignments_assigned_by",
                table: "referee_assignments",
                column: "assigned_by");

            migrationBuilder.CreateIndex(
                name: "IX_referee_assignments_fixture_id_competition_id",
                table: "referee_assignments",
                columns: new[] { "fixture_id", "competition_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_referee_assignments_referee_id",
                table: "referee_assignments",
                column: "referee_id");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "match_player_statistics");

            migrationBuilder.DropTable(
                name: "match_report_actions");

            migrationBuilder.DropTable(
                name: "match_reports");

            migrationBuilder.DropTable(
                name: "referee_assignments");
        }
    }
}
