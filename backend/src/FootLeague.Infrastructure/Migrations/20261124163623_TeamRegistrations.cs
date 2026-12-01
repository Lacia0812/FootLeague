using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class TeamRegistrations : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "players",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    identity_code = table.Column<string>(type: "character varying(50)", maxLength: 50, nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_players", x => x.id);
                });

            migrationBuilder.CreateTable(
                name: "teams",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    name = table.Column<string>(type: "character varying(150)", maxLength: 150, nullable: false),
                    created_by = table.Column<Guid>(type: "uuid", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_teams", x => x.id);
                    table.ForeignKey(
                        name: "FK_teams_users_created_by",
                        column: x => x.created_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "competition_teams",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    team_id = table.Column<Guid>(type: "uuid", nullable: false),
                    registration_status = table.Column<string>(type: "text", nullable: false),
                    submitted_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    decided_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    decided_by = table.Column<Guid>(type: "uuid", nullable: true),
                    rejection_reason = table.Column<string>(type: "text", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_competition_teams", x => x.id);
                    table.UniqueConstraint("AK_competition_teams_id_competition_id", x => new { x.id, x.competition_id });
                    table.CheckConstraint("valid_registration_status", "registration_status IN ('DRAFT','PENDING','APPROVED','REJECTED')");
                    table.ForeignKey(
                        name: "FK_competition_teams_competitions_competition_id",
                        column: x => x.competition_id,
                        principalTable: "competitions",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_competition_teams_teams_team_id",
                        column: x => x.team_id,
                        principalTable: "teams",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_competition_teams_users_decided_by",
                        column: x => x.decided_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "competition_team_players",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_team_id = table.Column<Guid>(type: "uuid", nullable: false),
                    player_id = table.Column<Guid>(type: "uuid", nullable: false),
                    full_name = table.Column<string>(type: "character varying(150)", maxLength: 150, nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_competition_team_players", x => x.id);
                    table.ForeignKey(
                        name: "FK_competition_team_players_competition_teams_competition_team~",
                        columns: x => new { x.competition_team_id, x.competition_id },
                        principalTable: "competition_teams",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_competition_team_players_players_player_id",
                        column: x => x.player_id,
                        principalTable: "players",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_competition_team_players_competition_team_id_competition_id",
                table: "competition_team_players",
                columns: new[] { "competition_team_id", "competition_id" });

            migrationBuilder.CreateIndex(
                name: "IX_competition_team_players_player_id",
                table: "competition_team_players",
                column: "player_id");

            migrationBuilder.CreateIndex(
                name: "uq_league_player",
                table: "competition_team_players",
                columns: new[] { "competition_id", "player_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_competition_teams_competition_id_team_id",
                table: "competition_teams",
                columns: new[] { "competition_id", "team_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_competition_teams_decided_by",
                table: "competition_teams",
                column: "decided_by");

            migrationBuilder.CreateIndex(
                name: "IX_competition_teams_team_id",
                table: "competition_teams",
                column: "team_id");

            migrationBuilder.CreateIndex(
                name: "IX_players_identity_code",
                table: "players",
                column: "identity_code",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_teams_created_by",
                table: "teams",
                column: "created_by");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "competition_team_players");

            migrationBuilder.DropTable(
                name: "competition_teams");

            migrationBuilder.DropTable(
                name: "players");

            migrationBuilder.DropTable(
                name: "teams");
        }
    }
}
