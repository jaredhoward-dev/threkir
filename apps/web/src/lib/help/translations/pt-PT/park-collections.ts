import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-collections',
	title: "Coleções de parques: assinale parques, ganhe distintivos, veja os perto de si",
	summary: "O que é uma coleção, como um parque fica assinalado, porque um parque com várias zonas conta uma vez, os quatro níveis de distintivo e como funciona Parques perto de si.",
	sections: [
		{
			heading: "O que é uma coleção de parques",
			blocks: [
				{ type: 'p', text: "Uma coleção de parques é uma lista de parques que vai assinalando ao correr um percurso de parque em cada um: os parques nacionais dos Estados Unidos, os parques da Virgínia. Encontra-as em [[route:/collections|Coleções de parques]] ou na faixa sob **Corra quando quiser**, em [[route:/races|Provas e percursos]]. Cada cartão mostra quantos parques tem a lista e, com sessão iniciada, quantos já assinalou, por exemplo **4 de 32**." },
				{
					type: 'list',
					items: [
						"Uma coleção é uma regra, não uma lista fixa. Quando um parque novo com um percurso é adicionado e cabe na regra, entra na lista por si só.",
						"A página de um parque indica, sob **Parte de**, as coleções em que está, com o seu progresso em cada uma.",
						"Abra uma coleção para ver a sua lista: cada parque, **Feito** ou **Ainda não**, e o dia em que o correu. Sem sessão iniciada a lista continua a aparecer, com a linha **Inicie sessão para ver quais já correu**.",
					],
				},
			],
		},
		{
			heading: "Como um parque fica assinalado",
			blocks: [
				{ type: 'p', text: "Um parque fica assinalado quando uma corrida sua é cronometrada em qualquer percurso de parque que ele contenha, pela mesma regra dos distintivos de parque: uma corrida a pé, gravada ou importada, que passa por todos os pontos de controlo de um percurso enquanto o percurso está aberto. O dia mostrado é o da primeira corrida nessas condições. Não há nada a premir: as marcas são calculadas a partir das suas corridas sempre que abre a lista." },
				{
					type: 'list',
					items: [
						"Um parque carregado como várias zonas é um só parque. As cinco zonas de Yellowstone são uma só marca, e a lista nomeia o parque inteiro, com o número de zonas ao lado.",
						"Um parque sem nenhum percurso aberto indica **Fechado por agora**. Fica na lista, mas só conta para o total quando um percurso reabrir, por isso um encerramento nem o bloqueia nem deixa um parque que ninguém pode correr.",
						"Uma corrida num percurso fechado não recebe tempo nem marca. Uma marca ganha com o percurso aberto só se mantém enquanto o percurso estiver aberto.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Uma corrida é comparada com os percursos de parque nos nossos servidores pouco depois de ser guardada ou importada. Uma marca nova pode demorar alguns minutos a aparecer." },
			],
		},
		{
			heading: "Os distintivos",
			blocks: [
				{ type: 'p', text: "Cada coleção tem a sua própria escada de distintivos com quatro níveis, ganhos com um quarto, metade, três quartos e a totalidade dos parques que podem ser corridos: bronze aos 25 %, prata aos 50 %, ouro aos 75 % e platina aos 100 %. A proporção é contada sobre os parques com um percurso aberto, o mesmo total que a lista mostra, por isso o distintivo e a lista coincidem sempre." },
				{
					type: 'list',
					items: [
						"Um distintivo nunca é retirado. Um parque adicionado à lista mais tarde baixa a sua proporção, mas mantém todos os níveis ganhos.",
						"Uma coleção com menos de três parques que se possam correr não atribui nenhum distintivo, por muitos que tenha corrido.",
						"Os distintivos de coleção aparecem com os seus outros distintivos no perfil e no feed, com o nome da proporção da lista e não da coleção, que a lista ao lado nomeia.",
					],
				},
			],
		},
		{
			heading: "Parques perto de si",
			blocks: [
				{ type: 'p', text: "No fim de [[route:/collections|Coleções de parques]], **Parques perto de si** lista os parques com um percurso mais próximos de um lugar. Na web, selecione **Usar a minha localização** e o navegador pede-a, ou escreva uma localidade ou código postal em **Localidade ou código postal** e escolha um dos lugares oferecidos; só são oferecidos lugares com um parque ao alcance. Na aplicação, a lista parte da última vista do mapa que consultou ou de uma localização que a aplicação já tem, sem perguntar. Escolha depois um raio sob **Num raio de**: 25, 50, 100 ou 200 km. Cada parque liga à sua página e mostra a que distância fica." },
				{ type: 'note', tone: 'tip', text: "A lista é calculada no seu dispositivo e o lugar serve apenas para a ordenar. A sua localização não é enviada para lado nenhum; uma localidade ou código postal que escrever é pesquisado no fornecedor de mapas, como qualquer pesquisa de lugares na aplicação. Nada fica guardado, por isso não há distintivo para ela e não é uma coleção que possa assinalar." },
			],
		},
	],
	sources: {
		"title": "9d7c7cbeb557dd85",
		"summary": "6a2d866195638646",
		"s0.heading": "8117e33c7184fac2",
		"s0.b0": "fe242f569e438a7d",
		"s0.b1.i0": "bae41ef2c1491695",
		"s0.b1.i1": "eb4e1d38c42d11c6",
		"s0.b1.i2": "b32a128786edfa3c",
		"s1.heading": "edbda43bb70c0160",
		"s1.b0": "4b3df8135899d763",
		"s1.b1.i0": "e6b944bdfa8ca26c",
		"s1.b1.i1": "9925ac8aee2a73dc",
		"s1.b1.i2": "784757b1e62fb5e7",
		"s1.b2": "6315fba145b403f9",
		"s2.heading": "31806a16d01d14d7",
		"s2.b0": "00300fe59f2fd598",
		"s2.b1.i0": "2530583b27428f53",
		"s2.b1.i1": "59ac5c9ffafb2a54",
		"s2.b1.i2": "2f6994c9f75a77a4",
		"s3.heading": "9955cd5f6584476f",
		"s3.b0": "614283446814924a",
		"s3.b1": "3a0454d49986641a",
	},
};
