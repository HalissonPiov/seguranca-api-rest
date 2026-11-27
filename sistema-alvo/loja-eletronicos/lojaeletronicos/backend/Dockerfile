# Imagem da API (Spring Boot) para o laboratório de Segurança em Redes.
# Build: o teste contextLoads exige banco, então o empacotamento pula os testes.
FROM maven:3.9.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -q -B dependency:go-offline
COPY src ./src
RUN mvn -q -B package -DskipTests

FROM eclipse-temurin:21-jre
WORKDIR /app
# Usuário sem privilégios; /app/uploads recebe as imagens enviadas pelo admin (WebConfig: file:uploads/)
RUN useradd --system --uid 10001 app && mkdir -p /app/uploads && chown app /app/uploads
COPY --from=build /src/target/*.jar /app/app.jar
USER app
EXPOSE 8090
ENV JAVA_TOOL_OPTIONS="-Xmx384m"
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
